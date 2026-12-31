# Quake 4 Native Metal 3 (`q4-metal`)

Native Apple Silicon Metal 3 renderer track for Quake 4 via pinned
[`themuffinator/openQ4`](https://github.com/themuffinator/openQ4) behind
`src/renderer/RenderModuleAPI.h`.

## Guardrails

- Zero OpenGL, zero `glmt`, zero Vulkan/MoltenVK, zero ANGLE, zero Wine, and zero Rosetta in our Metal build and `Quake 4 Native.app`. (`scripts/q4-metal.zsh ab` may build upstream MoltenVK `renderer-vk` strictly inside `$Q4M_WORK/ab/` for A/B comparison, never touching `build/darwin-arm64` or `Quake 4 Native.app`.)
- `q4-metal` lives solely in `q4mtl/`, `patches/openq4/`, `scripts/q4-metal.zsh`, `scripts/release/quake4-native.zsh`, `release/`, `app/`, and `docs/q4-metal.md`.
- Licensing: `q4mtl/` files are GPLv3 (matching openQ4's engine license). Upstream `LICENSING.md` (GPLv3 engine + DOOM 3 Additional Terms + Quake 4 SDK EULA for `src/game/`) stays intact. Never commit retail Quake 4 assets or anything under `work/`.
- We pin openQ4 to `a7de5978281600b10821c805e38d9af1ff769cb9`. We use upstream’s `net_masterCustom` and keep protocol 2.42 compatibility in patch 0047.
- Module and binary naming: upstream arch tags (`openQ4-client_x64`, `game_x64.so`, `renderer-mtl_x64.so` on Linux x86_64; `openQ4-client_arm64`, `game_arm64.dylib`, `renderer-mtl_arm64.dylib` on Apple Silicon).
- v1 scope boundary: classic Metal 3 renderer baseline (Slices #1 through #10). Stretch items (`r_q4mRenderThread 1`, compute `r_gpuSkinning`, shadow maps) are intentionally kept out of v1.

## Architecture and tree layout

- `patches/openq4/0001-meson-renderer-mtl.patch`: Meson options (`build_renderer_mtl`, `renderer_mtl_only`, `q4m_backend`, `build_dedicated`), mutual exclusion against GL/VK/GLES/static-VK/dedicated under `renderer_mtl_only`, macOS 15.0 deployment target and ObjC++ client defines, GL-free module-only client, `meson_sources.py --emit renderer_mtl`, and `subdir('src/renderer/Metal')`.
- `patches/openq4/0002-loader-metal-api.patch`: `RENDER_MODULE_API_METAL` (`mtl`/`metal`), Metal-only default/ladder with no OpenGL fallback or config rewrite, `Common.cpp` recognition of `"Metal"` as a modern non-GL renderer for performance preset detection, `SettingsDisplayService.cpp` desktop API recognition, and `OPENQ4_RENDERER_MTL_ONLY` guard in `posix_syscon.cpp`.
- `patches/openq4/0003-window-metal-surface.patch`: bumps `RENDER_API_VERSION` to 45 (upstream is 44), adds `RENDER_SURFACE_METAL = 2` and `CreateMetalView`/`DestroyMetalView` (via `SDL3_RunOnAppleMainSync` on Apple, owning and preserving `s_sdlMetalView` alongside `s_sdlWindow` across `Com_ReloadGameModule_f`/`vid_restart` and safely deferring `CFRelease` by one main-queue turn on window destruction for `libMTLHud`), retires the splash window and raises the visible game window on Darwin fullscreen/windowed startup, prints `SDL3: graphics bridge: Metal` under `OPENQ4_RENDERER_MTL_ONLY`, maps `RENDER_SURFACE_METAL` to `SDL_WINDOW_METAL` on Apple, and compiles out `SDL_vulkan.h`, MoltenVK pinning, Vulkan surface calls, and `SDL_GL_*` setup under `OPENQ4_RENDERER_MTL_ONLY`.
- `patches/openq4/0004-nongl-module-hooks.patch`: `OPENQ4_RENDERER_NONGL_MODULE` and `RendererBackendHooks.h` (`R_BACKEND_HOOK(name)` -> `VK_##name` / `Q4M_##name`) across shared renderer files while leaving VK-only subsystems (shadow maps, ray tracing, VK pipeline cache, VK render thread modes 1/2) under `OPENQ4_RENDERER_VK_MODULE`.
- `patches/openq4/0005-qgl-types-only.patch`: defines `OPENQ4_NO_GL_HEADERS` across all targets (including Darwin ObjC/ObjC++) when `renderer_mtl_only=true`, drops `subproject('glew')` and `glew_headers_dep`, routes `src/renderer/qgl.h` to `Metal/compat/q4m_gltypes.h`, avoids `OpenGL/FramebufferSamples.h`, and replaces macOS `CGLQueryRendererInfo` in `macos_compat.mm`.
- `patches/openq4/0006-policy-tests-fork.patch`: excludes upstream's anti-native-Metal policy tests (`macos_native_backend_containment.py`, `macos_moltenvk_policy.py`) from `tools/validation/openq4_validate.py` and updates the six Vulkan source-contract tests for `OPENQ4_RENDERER_NONGL_MODULE` / `R_BACKEND_HOOK`.
- `patches/openq4/0008-proto285-browser-connect.patch`: Stage 1 S1.1 + S1.2 retail protocol `2.85` server browser (`net_retailMaster` defaulting to `master.quakehub.net:27650`, dual `2.43`/`2.85` `getServers` queries, `infoResponse` Q4 trailer + `OSMask & 1` check, `[openQ4]`/`[1.4.2]`/`[Q4Max]` Join Game tags) and retail `2.85` connect handshake (5-byte `challenge`, `fs_game` reload preserving `retail285` mode via `net_clientRetail285`, exact `2.85` `connect` with OS `0` and no capability tag, Gate G1 `authrequired`/`#str_107204` wait handling, optional local `q4base/q4key` `gameAuth` with `SecureZero` redaction, safe `pureServer` parse pending S1.3, and `connectResponse` handling pending S1.4).
- `patches/openq4/0009-proto285-pure.patch`: Stage 1 S1.3 retail `si_pure 1` support (`baseoq4` `PURE_NEVER`, `pak018.pk4` exclusion, retail `(checksum, path)` `pureServer` parse and `PURE_RESTART`, OS-0 `gamex86.dll` disk-scan pak checksum resolution, and bit-exact retail decl MD5 with `inlineGuide` parity).
- `patches/openq4/0010-proto285-channel-messages.patch`: Stage 1 S1.4 + S1.5 bidirectional retail `2.85` `idMsgChannel` (no 2-byte challenge tag, 1,300-byte fragments, 3-bit zero-run compression in both directions), S→C reliable (`0..9`) and unreliable (`0..3`, no `commandSlack`) maps with live `CLIENTINFO` checksum, `SYNCEDCVARS`, `ENTERGAME`, `CLIENT_TAGS`, and `RESEND_USERINFO` handling, and the `1.4.2` C→S `USERCMD` delta writer (`WriteRetailUserCmdDelta`).
- `patches/openq4/0011-proto285-runtime-tick.patch`: Stage 1 S1.6 runtime game tick rate derived from `si_fps` (`30..240` CVar range) using retail `1.4.2`'s integer msec formula (`90` -> `11 ms`, `240` -> `4 ms` = `250 Hz`), preserving openQ4's exact `60 Hz` (`16/17/17 ms`) ladder as the default for local/SP/`2.43` `60 Hz` sessions, keeping `com_frameTime` monotonic across rate transitions, syncing `idGameLocal` `mHz`/`msec` and `Player::UpdateAir` without changing `idCommon`'s vtable or `GAME_API_VERSION` (`66`).
- `patches/openq4/0012-proto285-game-live.patch`: Stage 1 S1.7 live `game_arm64.dylib` protocol `2.85` connection wiring, bidirectional retail decl remapping, live `ClientReadSnapshot`/`ClientApplySnapshot`/`ReadRelayedUsercmd`, and retail vote/reliable guards.
- `patches/openq4/0013-proto285-q4max-duel240.patch`: Stage 2A / P7 native Q4Max `0.82` `Duel240` wire & prediction layer (`fs_game="q4max"` OS-0 disk-scan pure pak resolution, `authrequired` `CDK_WAIT` backoff, tagless `ASYNC_WRITE_TAGS = 0` snapshots, Q4Max `idPlayer`/`idProjectile`/`GameState` bit-deltas, compact `HITSCAN`/`EFFECT` unreliables, compact `GAMESTATE` `id=21`, and safe handling of Q4Max reliables `>= 39` and unreliables `>= 4` while preserving 100% of `openQ4 2.43` and vanilla `1.4.2` `q4mp` `2.85`).
- `patches/openq4/0014-proto285-retained-ui-osmask.patch`: keeps openQ4's RetainedUI (`guis/menu/*.rui`, `guis/loading/*`, `guis/hud/*`, and stock backing menus/HUD) active when retail `2.85` / `q4max` / `q4mp` mod packs ship legacy `.gui` or `default.cfg` overrides, restores `fs_game` to `baseoq4` on disconnect back to the main menu (never interrupting `PURE_RESTART`, mod switches, or `RELOAD`), shows user-visible `MessageBox` popups on retail `PURE_MISSING` and `PURE_NODLL`, lifts the `si_uiTargetProtocol >= 2` kick-vote menu gate in `RetainedVoteRefusal` under `RetailSnapshotFormat()`, and reads Quake 4 `1.4.2`'s per-player `clan` cstring in `ProcessInfoResponseMessage` so populated servers with clan/bot tags parse `OSMask` cleanly.
- `patches/openq4/0015-proto285-auto-download.patch`: implements retail `2.85` HTTP/HTTPS `.pk4` auto-download via runtime `dlopen` `libcurl` (`Sys_PakHttpGet`, no redirects, 256 MiB default cap `net_clientDownloadMaxBytes`), batched `downloadRequest` / `downloadInfo` negotiation (4 paks/batch with adaptive truncation recovery for 1,024-byte server URL buffers), strict path/gamedir/stock-pak/symlink/binary guards, staged `.tmp` MD4 zip-CRC verification before atomic commit and `FS_AddVerifiedZipFile`, RetainedUI download progress (`DownloadProgressBox`), and automatic post-download `PURE_RESTART` into `ENTERGAME`.
- `patches/openq4/0016-retained-ui-competitive-240.patch`: adds `240 Hz (Q4Max)` (`si_fps 240` -> `4 ms` / `250 Hz` tick) and a bot-friendly `Q4Max 240 (Bots OK)` (`competitive_q4max_240`, `BOTS_CAN_READY = 1`, `MIN_ACTIVE_HUMANS = 1`, `si_fps 240`, `si_itemTimers 1`, never touching `r_forceAmbient`) match profile in Create Server (`retained_create_server.py`, `MatchRules.{h,cpp}`, `Session_menu.cpp`), plus client-only `cl_gunBob` (`0.0..1.0` in `Player.cpp::CalculateViewWeaponPos`) and Settings -> Game rows for `g_gunViewStyle`, `g_weaponFovEffect`, and `cl_gunBob` (`retained_game.py`, `retained_tooltips.py`, `UserInterfaceRetained.cpp`, `Session.cpp`, all 12 `*_openq4.lang` tables); `scripts/q4-metal.zsh fetch` regenerates the 6 affected `.rui` documents via `tools/ui/build_retained_screens.py` before Meson packs `baseoq4/pak0.pk4`, `pak3.pk4`, and `openq4_paks_generated.h`. Because this updates `baseoq4/pak0.pk4` (which is `PURE_ALWAYS` outside retail mode), stock openQ4 2.43 builds at `a7de5978` and this build cannot join each other's `si_pure 1` servers; retail 2.85 (`q4mp`/`q4max`) pure mode is unaffected because `baseoq4` remains `PURE_NEVER`.
- `q4mtl/`: GPLv3 renderer overlay rsynced into `work/q4m/src/src/renderer/Metal/`, including checked-in `q4mtl/compat/q4m_gltypes.h` (ABI-verified GL typedefs, Khronos/GLEW cross-checked enums, and `gl* -> q4m_gl*` renames), MSL 3.1 shaders (`q4mtl/shaders/*.metal`, compiled offline to `q4mtl.metallib`), `q4mshadercheck.m`, `q4mfixture.cpp`, `pngcheck.c`, and `q4m_arbscan.py`.
- `scripts/q4-metal.zsh`: single entry point for `verify`, `verify-mac`, `metal-probe`, `fetch`, `deps`, `gen-gltypes`, `build`, `audit`, `shadercheck`, `fixture`, `smoke`, `soak`, `soak-long`, `shot`, `ab`, `arbscan`, `source`, `check`, `use`, `prefs`, `collect-logs`, `apply-defaults`, `import-config`, `bundle`, `bundle-dry`, `play`, `stop`, `status`, and `logs` on both Linux and macOS. Worktree outputs live in `work/q4m/`. The host cache is described below.
- `scripts/release/quake4-native.zsh`: `release-native.zsh` hooks (`release_build`, `release_macho`, `release_check` with `--dry` Linux support, and the complete mixed-license manifest for `cz.jandrly.quake4native`).
- `release/` and `app/`: macOS 26/27 Liquid Glass `AppIcon.icon`, release notes, and art notice, paired with `Q4NativeOnboardingModel.swift` and `Q4NativeOnboardingViews.swift` in `app/`.
- We run `scripts/check-q4m-patches.zsh` to verify that each patch applies cleanly to `a7de5978` and touches only its declared files.

## openQ4 v0.16.0 on Metal

- The pin is the released `v0.16.0` tag. Our stock compatibility pak built from it is byte-identical
  to the released `pak0.pk4` (sha256 `817bfa9d12e2fc9edfff351bfb77a805a7b815474a9dc2c3c79b353cb10f040f`).
- `q4mtl` follows upstream's new player outlines and rim light: line-of-sight rings win over rings
  seen through walls, `r_playerOutlineOccludedAlpha` dims the part behind a wall, and
  `cl_player_outline_distance_fade` thins distant rings.
- `r_emissiveFillLights` and `r_vrr` work on Metal. With `r_vrr 1`, V-Sync stays on.
- Metal does not draw `r_contactShadows`, `r_skinSubsurface`, `r_decalSurfaceResponse`,
  `r_decalLitHighlights`, `r_smokeLighting`, `r_dither`, `r_hdrToneMapCurve`, `r_hdrScotopic`,
  `r_hdrColorGradeLut` or `r_lowLatency`. All default to off, and Settings doesn't offer them.
- Upstream's `net_serverRunId` check now clears bots left over from a stopped server, so patch 0032
  no longer carries its own cleanup.
- v0.16.0 uses a join password once and then clears it. Patch 0048 keeps it, for the same server
  only, while the engine restarts to load that server's paks.

## Loading on Metal at 0416c1e5 (2026-12-12, #239)

Warm launches reached the first active draw in a median **2,762 ms**. This measures
cache state within the new build. There is no old-pin baseline for a speedup claim.

| Milliseconds, median [range] | Cold | Warm |
|---|---:|---:|
| Launch to Common Initialization Complete | 1,013 [1,011–1,326] | 931 [930–944] |
| Engine map load, including first-frame warm-up | 1,512 [1,498–1,524] | 1,478 [1,467–1,481] |
| Launch to first active draw | 2,888 [2,865–3,198] | 2,762 [2,751–2,777] |

Five cold/warm pairs ran on an idle M5 Max (18 CPUs, one-minute load 0.81–1.47).
Each launch used a new release client process at c990be4, the Steam 2211 depot,
dummy SDL video and audio, `Q4M_OFFSCREEN=3840x2160`, Metal, sound and intro
videos off, `com_skipLoadingContinue 1`, `g_autoSkipCinematics 1` and
`+map game/airdefense1`. Each pair started with an empty private home/save
directory seeded with the same post-preset config and config.spec. Warm reused
the generated files with those two settings files restored. The OS page cache
stayed warm and Metal reported an archive hit on all ten launches. Both
`com_levelLoadModernization` and `image_mipStreaming` stayed at their default 0.

A monotonic clock timestamped terminal lines from process creation. The client
reported the map interval in `Map load phases`. Its first active draw armed a
delayed cfg that printed `listAssetResidency` and quit. All ten reached that cfg,
exited 0 and logged `pso_after_frame1=0`. The table excludes the delay and shutdown.
In pair order, cold/warm map milliseconds were 1512/1467, 1498/1468, 1523/1481,
1524/1478 and 1508/1479. Media finish fell from 213 to 168 ms at the median,
mostly renderer work. Game initialization (547–557 ms) and settling the first
frames (482–494 ms) still account for about 70% of the load.

### Separate functional runs

- A separate `sample` captured decl pre-parsing, animation prefetch and batched
  AAS loading. The client started 17 workers and prefetched 984 animation references.
  `vmmap` showed mapped retail PK4s. `verifyFastMapParse` matched all 64 maps.
- With `com_levelLoadModernization 1` and `com_levelLoadCacheReport 1`, a warm
  airdefense1 launch matched the manifest, replayed and decoded 512 entries
  and logged 198 generated hits with zero misses. The .oqgc header was OQ4C v2.
  Damaging the private world cache magic caused one rejection and one rewrite,
  197 hits, zero writer failures and a final manifest at join.
- The upstream game-mode smoke sequence passed from airdefense1 through a
  loopback q4dm1 server to hub1. Both resident switches ran in place. With
  128 MiB retention, q4dm1 reused 783 textures and 32 models. Opt-in mip streaming
  finished 339, 106 and 248 promotions respectively. The same sequence passed
  with synchronous jobs, mmap off, full reloads, retention 0 and streaming off.
- Retail 2.85 pure mode needs both inline-guide expansion and the checksums of
  overridden stock declarations in the parallel parser. Scenario 6 matched
  `id_perftest.ndmo85` at `0x3b164158` (17,084 decls, 21 pure paks). The full
  unrestricted Steam depot gave `0x19357ad7` (17,085 decls).
- Game ABI remains 67. Metal render ABI 45 retains the worker and screenshot
  services from 41 and 42. The 12 dictionaries use 234253–234259 and 600075–600084 for the fork.
  Linux and macOS generated pak0 MD5 `65c639138e8471844ce789c2d39a8165`.

## Zero-retail headless fixture

`q4mtl/tools/q4mfixture.cpp` writes `work/q4m/fixture/q4base/zz_q4mfixture.pk4` (31 synthetic
entries: `materials/q4m_fixture.mtr` including `q4m/glossy`, `q4m/decal`, `q4m/fogLight`,
`q4m/blendLight`, `q4m/mirror`, `q4m/heathaze`, `q4m/glass`, `q4m/bumpyenv`, `q4m/monochrome`,
`lights/q4m_{point,projected,ambient}`, procedural TGAs including light falloff/projection maps,
6 cubemap faces, BC1/BC3 DDS textures with exact RGB565 endpoints, `effects/q4m_particles.fx`,
and `guis/q4m_test.gui`), `autoexec_q4m.cfg`, `q4m_soak.cfg`, `q4m_shot.cfg`, `q4m_gamma_fb.cfg`,
and a 22-byte empty ZIP `pak001.pk4` so openQ4's `fs_basepath` probe accepts the synthetic
fixture without falling back to system install discovery.

Headless smoke/soak/shot runs pass `+set fs_validateOfficialPaks 0 +set g_allowAssetlessStartup 1`
and `CI=1`. `q4mTestScene 0..8 [out.png]` builds procedural `idRenderWorld` scenes in memory
(no `.map`/`.proc` files) exercising depth fill, classic interactions, same-segment two-sided
stencil shadows (`r_shadows 0/1`, Z-pass and Z-fail with `MTLDepthClipModeClamp`), specular
highlights, multi-light + projected spotlight + polygon-offset decal, skybox/alpha-test/additive
ambient stages, fog and blend lights, direct mirror subviews with oblique near clip, soft
particles and BSE beams (`Depth32Float_Stencil8` blit + `depth2d<float>`), remote camera +
`mirrorRenderMap` + `_currentRender` + `portalSky` + multi-attachment RT, heat-haze/glass/bumpyEnv/monochrome
material programs, `RC_PRESENT_SCALED_SCENE`, and `MTLStorageModePrivate` + `Untracked` static GPU
geometry promotion.

## Runtime controls

- `r_q4mRingMegs` CVar: per-slot Shared+Untracked dynamic ring buffer size in MiB (`4..128`, default `16`).
- `r_multiSamples` CVar: MSAA sample count (`0`/`1`, `2`, `4`) backed by Private MSAA colour and depth attachments (`StoreAndMultisampleResolve` across split segments).
- `Q4M_PRESENT`: `async` (default, dedicated presenter thread blitting to `CAMetalLayer`), `tear`, `mailbox`, or `wait`. `r_swapInterval >= 1` forces vsync.
- `Q4M_ONE_ON_ITS_WAY`: composited frame pacing for async presentation (default `1`).
- `Q4M_METALLIB`: override path for prebuilt `q4mtl.metallib` (checked before `dladdr`, `../Resources/`, `NSBundle`, and executable directory).
- `Q4M_INPLACE_GAMMA`: Apple Silicon in-place tile gamma (`colormap_tile_fs` reading `[[color(0)]]`) is on by default (`1`); set `Q4M_INPLACE_GAMMA=0` to force the fallback `colormap_fs` pass into a per-slot present texture.
- `Q4M_FLIP_TRACE`: enables flip trace output (`S`/`W`/`N`/`F`/`L`/`C` lines compatible with `../shared/applauncher/flipread.py`) and `CVDisplayLink` tracking (idle when unset).
- `Q4M_BINARY_ARCHIVE`: `MTLBinaryArchive` PSO cache in `~/Library/Caches/<bundleid>/` keyed on GPU name, macOS version, `q4mtl.metallib` SHA-256, renderer binary SHA-256, and MSAA sample count (on by default; set `Q4M_BINARY_ARCHIVE=0` to turn it off; automatically bypassed when `MTL_SHADER_VALIDATION` is active because `MTLGPUDebugDevice` expects shader-validation AIRNT scripts and crashes when opening a non-validation archive).
- `Q4M_STATS=N`: emit one telemetry line every `N` frames and at shutdown (silent when unset).
- `Q4M_DEBUG=1`: promote renderer lifecycle lines to console (silent when unset).
- `Q4M_OFFSCREEN=1` (or `Q4M_OFFSCREEN=WxH`): headless off-screen Metal mode (no `CAMetalLayer`, no presenter thread). `1` uses `1024x768` (default for `shot`); `WxH` (`64..8192`) sets the exact off-screen pixel framebuffer size (used by `ab` for 4K runs).

## App bundle, FirstStart, and licensing

- `scripts/q4-metal.zsh bundle` builds `Quake 4 Native.app` (`cz.jandrly.quake4native`) on macOS with `OpenQ4RuntimeLayout=self-contained-v1`, `LSSupportsGameMode=true`, `LSApplicationCategoryType=public.app-category.action-games`, `NSHighResolutionCapable=true`, and `LSMinimumSystemVersion=15.0`.
- `Contents/MacOS/launch` is compiled from `../shared/applauncher/applauncher.c` so Game Mode engages automatically.
- `Contents/Frameworks/` holds `renderer-mtl_arm64.dylib`, `game_arm64.dylib`, `libSDL3.0.dylib`, and dynamically linked `libopenal.1.dylib`.
- `Contents/Resources/` holds `q4mtl.metallib`, `baseoq4/{mod.json,*.pk4}`, `launcher.conf` (no `Q4M_STATS`, no hardcoded `com_maxfps`, no build-host paths, no `GLMT_`/`WINE`), `first-start.conf`, Liquid Glass `Assets.car` + `AppIcon.icns`, `Licenses/` (GPLv3 + DOOM 3 Additional Terms, Quake 4 SDK EULA, OpenAL Soft LGPL collateral + source tarball, SDL3, RmlUi, JsonCpp, libtess2, zlib-ng, stb_vorbis, BarlowCondensed, applauncher), and `source/` (openQ4 commit pin, `patches/openq4/`, `q4mtl/`, `applauncher/`, build scripts).
- `FirstStart` (`app/Q4NativeOnboarding{Model,Views}.swift`) reuses `ql-native`'s zero-Wine onboarding flow skinned in `Theme.q4` green with Quake 4 hero/logo art, native macOS Steam Library and `app_2210/depot_*` detection, manual folder picker, opt-in Quake 4 and Q4Max `.cfg` import, Metal Performance HUD toggle, frame cap picker defaulting to `240` (`Config`/`125`/`240`/`Uncapped`), and visible source/data paths.

### Q4Max `0.82` (`Duel240`) support, `.cfg` import, and legacy preset cleanup

Native `Quake 4 Native.app` connects directly to live Q4Max `0.82` `Duel240` servers (`protocol 2.85`, `si_fps 240` = `4 ms` / `250 Hz` tick, `si_pure 1`) using our arm64 `game_arm64.dylib` wire layer while keeping all openQ4 QoL & Metal 3 features (4K Metal 3, RetainedUI, Brightskins/Outlines, OpenAL Soft, SDL3 raw mouse).

- **Installing your own `q4max/` paks (never bundled):** Unpack your `q4max082.zip` so the `q4max/` folder (containing `zz-q4max-media-082.pk4` and `zz-q4max-game-082.pk4`) sits beside `q4base/` in your Quake 4 data directory (`~/Library/Application Support/Quakes on Mac/games/quake4/data/current/q4max/`), or include `q4max/` beside `q4base/` in the Quake 4 folder imported during FirstStart (optional `q4mp/*.pk4` and `q4max/*.pk4` files are copied alongside `q4base/`). openQ4 (`a7de5978`) also exposes Brightskin, Rim Light, Outline, Force Model, and HUD options directly in its in-game Settings menu.

- **One-time legacy preset cleanup:** Installs that previously turned on the removed FirstStart Competitive preset (`baseoq4/q4m_competitive.cfg`, the `// BEGIN q4-metal managed competitive preset` block in `baseoq4/autoexec.cfg`, `$Q4M_WORK/preset-backup.cfg`, or `preset=` in `prefs.conf`) are automatically cleaned up once on `source`, `prefs`, `apply-defaults`, or `import-config` when the client is not running: `q4m_competitive.cfg` is deleted, the managed `autoexec.cfg` hook is removed (preserving any user lines), managed preset cvars are stripped from `baseoq4/openQ4Config.cfg` with `preset-backup.cfg` restored, and stale `preset=` entries are cleared from `prefs.conf`.
- **Q4Max `.cfg` cvar importer (`scripts/q4-metal.zsh import-config <file-or-dir>` or FirstStart `Import .cfg…` / `Import Config`):**
  - Runs in pure zsh (zero `python3` or `perl`). Accepts a single `.cfg` file (`q4max.cfg`, `autoexec.cfg`, `Quake4Config.cfg`) or a config directory (`q4max/`, `q4base/`, or a Quake 4 root directory; auto-detection prefers `q4max/` over `q4base/` when both exist).
  - Keeps key binds, `sensitivity`, `m_yaw`, `m_pitch`, crosshair settings, player name, and other openQ4-compatible cvars.
  - Translates known legacy Q4Max cvars to openQ4 equivalents (`cg_simpleItems` to `g_simpleItems`, `cg_fov`/`fov` to `g_fov`, `name` to `ui_name`, `cg_drawGun` to `ui_showGun`, `cg_enemyModel`/`cg_teamModel`/`cg_forceModel` and `pro_strogg`/`pro_marine` aliases to `g_forceModel`/`g_forceMarineModel`/`g_forceStroggModel`, `cg_brightSkins` and `cg_enemyColor`/`cg_teamColor` to `cl_player_brightskin_*` and `cl_player_visibility_*`, `cg_hitsounds` to `hud_hitSound`, `g_crosshairBlink` to `hud_crosshairHitFlash`, `cg_crosshairColor` to RGBA `g_crosshairColor`, `cg_railColor`/`color1` to `ui_hitscanTint`, `cg_drawSpeed` to `hud_showSpeed`, `hud_showSpecTimers`/`g_allowSpecTimers` to `hud_itemTimers`/`si_itemTimers`, explicit `r_forceAmbient` to `r_forceAmbient`, `com_maxfps` to `com_maxfps` plus the matching launcher FPS cap preference).
  - Strips legacy OpenGL, Vulkan, Windows, hardware-tier, incompatible lighting, mod, and PunkBuster cvars (`r_renderApi`, `r_renderer`, `r_glDriver`, `r_opengl*`, `r_vk*`, `r_ambientScale`, `r_fullbright`, `win_*`, `in_dinput*`, `s_driver`, `s_libOpenAL`, `fs_game`, `fs_*path`, `pb_*`, `com_machineSpec`, `com_videoRam`) so imported configs cannot break Metal 3, force flat fullbright lighting, or carry over legacy hardware limits.
  - Merges startup files (`Quake4Config.cfg`, `q4max.cfg`, `autoexec.cfg`, or an explicitly chosen `.cfg` file) one-shot into `$Q4M_HOME/baseoq4/openQ4Config.cfg` (without leaving `q4base/autoexec.cfg` behind) so subsequent in-game edits persist, and writes auxiliary files (such as `server.cfg`) into `$Q4M_HOME/q4base/` for manual `exec`.

## Material program coverage and post-process

Zero runtime shader compilation is performed (`newLibraryWithSource` and `MTLCompileOptions`
are never called). Material stages with `vertexProgram`/`fragmentProgram` or `glslProgram`
dispatch through prebuilt MSL functions in `q4mtl/shaders/q4m_material.metal`, gated by
canonical ARB family names (plus a hash-only retail ARB table in `q4mtl/q4m_programs.cpp`)
and CRLF-normalized SHA-256 source signatures for openQ4's GPL GLSL shaders. Unknown or
hash-mismatched programs skip cleanly, warn once per `(program, reason)`, and increment
`prog_skip`.

| Kind | Program / Texgen | Native MSL Entry Points | Gating |
|---|---|---|---|
| ARB | `bumpyEnvironment.vfp` | `bumpyenv_vs` / `bumpyenv_fs` | Canonical name (retail hash table pending Mac retail scan) |
| ARB | `heatHaze.vfp` | `heathaze_vs` / `heathaze_fs` (`fc_haze` 0, 3) | Canonical name (retail hash table pending Mac retail scan) |
| ARB | `heatHazeWithMask.vfp`, `heatHazeGrayWithMask.vfp` | `heathaze_vs` / `heathaze_fs` (`fc_haze` 1, 4) | Canonical name (retail hash table pending Mac retail scan) |
| ARB | `heatHazeWithMaskAndVertex.vfp` | `heathaze_vs` / `heathaze_fs` (`fc_haze` 2, 5) | Canonical name (retail hash table pending Mac retail scan) |
| ARB | `monochrome.vfp` | `material_st_vs` / `monochrome_fs` | Canonical name (retail hash table pending Mac retail scan) |
| ARB | `arbFP1_Glass.vfp`, `nvFP20_Glass.vfp` | `glass_vs` / `glass_fs` | Canonical name (retail hash table pending Mac retail scan) |
| Texgen | `TG_GLASSWARP` | `glasswarp_vs` / `glasswarp_fs` | Fixed material texgen |
| GLSL | `glsl/SniperStretch2.glsl` (`pak0`: `hs/SniperBlur*`) | `material_sniper_stretch2_vs` / `material_sniper_stretch2_fs` | SHA-256 source pair |
| GLSL | `smaa_edge.fs`, `smaa_weights.fs`, `smaa_blend.fs` (`pak0`) | `material_st_vs` / `material_smaa_*_fs` | SHA-256 source pair |
| GLSL | `blur.fs` (`pak0`: `postprocess/blur`) | `material_st_vs` / `material_depth_aware_blur_fs` | SHA-256 source pair |
| GLSL | `glsl/displacement.glsl`, `glsl/multiplyblend.glsl`, `glsl/displacementcube.glsl` | `material_color_vs` / `material_displacement_cube_vs` + `material_*_fs` | SHA-256 source pair |
| GLSL | `glsl/{displacementTwoStage,ghostPulling,displacement2,depthTexture,depthTexture2,blur,medlabs,al,water}.glsl` | `material_*_vs` / `material_*_fs` | Built-in default (no authored source) or SHA-256 |
| Post | `RB_ApplyColorMappingsToBackBuffer` (`r_gamma`, `r_brightness`) | `fullscreen_vs` + `colormap_tile_fs` (`[[color(0)]]`) or `colormap_fs` fallback | Final default-target draw / per-slot present tex |
| Post | `RC_PRESENT_SCALED_SCENE` (`r_resolutionScale` modes 2 & 3) | `fullscreen_vs` + `scale_fs` | Linear sharpened (mode 2) or nearest texel read (mode 3) |

- Bloom default finding: `content/baseoq4/pak0/openq4_defaults.cfg` sets only `bind "q" "_weaponWheel"`, `r_bloom` defaults to `0` in `RenderSystem_init.cpp`, and every stock preset sets `r_bloom "0"`. Classic bloom is omitted from v1.
- Hash-only retail scanner (`q4m-arbscan`): `scripts/q4-metal.zsh arbscan` runs the self-test and scans `work/q4m/fixture/q4base` plus openQ4 `pak0` (asserting 0 uncovered programs and `skipped_large=0`). Pass a retail directory (`scripts/q4-metal.zsh arbscan "/path/to/q4base"`) to print only program names, reference counts, coverage status, `skipped_large` count, and SHA-256 hashes (zero shader text). `--fail-uncovered` fails whenever `uncovered > 0` or `skipped_large > 0`.

## Build, audit, and verification commands

```zsh
scripts/q4-metal.zsh fetch
scripts/q4-metal.zsh deps
scripts/q4-metal.zsh gen-gltypes --check              # Linux (Khronos headers in /usr/include/GL)
scripts/q4-metal.zsh build
scripts/q4-metal.zsh audit
scripts/q4-metal.zsh shadercheck
scripts/q4-metal.zsh fixture
scripts/q4-metal.zsh smoke
scripts/q4-metal.zsh soak
scripts/q4-metal.zsh soak-long --minutes 3 --frames 250000 --restarts 50
scripts/q4-metal.zsh focus-check                      # macOS only: FirstStart handover focus/input + MTL_HUD_ENABLED=1 reload stress
scripts/q4-metal.zsh shot
scripts/q4-metal.zsh arbscan
scripts/q4-metal.zsh ab --rounds 5 --frames 300       # macOS only (use --dry-run on Linux)
zsh scripts/release/quake4-native.zsh release_check --dry
zsh scripts/test-q4-native-bundle.zsh
zsh scripts/check-q4m-patches.zsh
```

### Dispatcher and worker verification

Run `scripts/q4-metal.zsh verify --scope auto` from the branch. Add `--base <ref>`
to override `origin/quake/q4-metal`, or `--dry-run` to print the selected scopes.
The default without `--scope` is `full`. Each command fetches the pinned sources
and prepares dependencies. The common engine checks apply the patch checker in a
temporary checkout, then run `build`, `audit`, `fixture` and `smoke` once.

| Scope | Common engine checks | Additional checks |
|---|---|---|
| `renderer` | Yes | `shadercheck`, `shot` (null backend on Linux, Metal pixels on macOS) |
| `ui` | Yes | `test_retained_*.py`, including the built pak0 MD5 against the generated header |
| `net` | Yes | `q4-proto-harness.zsh test` (includes retained tests) and `client-e2e` |
| `bundle` | Build and audit on macOS only | `test-q4-native-bundle.zsh` including dry release checks. On macOS also stage the shared app with FirstStart, sign, verify and run `release_check` |
| `full` | Yes | All four scopes plus `soak`, `arbscan` and Linux `gen-gltypes --check` |
| `auto` | According to union | Combine scopes for files in `git diff --name-only <base>...HEAD`, including both sides of renames |

Renderer sources, shader checks and patches 0001–0006 select renderer. Retained
patches and tests select UI, protocol patches and harness files select net.
The mixed protocol/UI patch selects both, and MetalFX selects renderer and UI.
FirstStart, q4native, the Swift kit, Q4 artwork, release hooks and bundle tests
select bundle. Unknown paths (including the driver script itself), empty diffs
and docs-only diffs select full. Commit edits before using auto.

Run `focus-check`, `soak-long` and the MoltenVK comparison separately from
unattended PR checks.

### Shared build cache

`Q4M_CACHE_DIR` defaults to `${XDG_CACHE_HOME:-$HOME/.cache}/q4-metal`.
It holds verified archives and Meson wraps in `tarballs/`, SDL3 and OpenAL in
`deps/<sha256>` keyed by platform and both version/checksum pairs, and the
optional `ccache/` (10G by default, configurable via `Q4M_CCACHE_MAXSIZE`).
`Q4M_DEPS` overrides the prefix. Writers use `mkdir` locks. Meson and CMake
use ccache when available. Without it the build keeps upstream PCH.

`openq4.git` keeps a shallow pin so upstream packs only the sparse assets.
With full history, upstream expects the omitted generation files for pak1 and
pak2. Git may decline a shallow `--reference-if-able`, so fetch also records
the mirror's object directory explicitly as an alternate. A patch digest names
a Git tree with the generated screens. Reading that tree updates only changed
files and keeps the checkout's HEAD at the original pin. Keep the mirror while
using its checkouts. After clearing the cache, rerun `fetch` and `deps`.

For an idle, locked Mac restage use

```zsh
Q4M_BUNDLE=shared Q4M_APP='/tmp/q4m-mac-work/Quake 4 Native.app' \
  Q4M_WORK=/tmp/q4m-mac-work scripts/q4-metal.zsh bundle --fast
```

A shared ad-hoc bundle also takes this path automatically. Reuse requires a
valid signature, identical shared launcher configuration and matching
`.q4m-swift-stamp` for the template, Swift sources, resources and dependencies.
Changed binaries are stripped and signed, changed packs and shaders are copied,
and the corresponding source follows patch and renderer changes. The app is
signed again and checked with `codesign --verify --deep --strict` and
`release_check`. A stale stamp or launcher forces a complete rebuild. Release
and custom FirstStart builds always use the full path.

### Build measurements, 2026-12-12

I timed `fetch`, `deps` and `build` together with zsh's `EPOCHREALTIME` in
five fresh worktrees per host at `02d0560` plus this change. Git transports
were limited to local files. Each worktree had an empty work directory,
shared host caches, release flags and its own `CCACHE_STATSLOG`. I checked
`ccache --show-log-stats`, the five packs, linked binaries and `audit` for
each run. Setup of the outer worktree and audit time are excluded.

| Host | Warm seconds in run order | Median | Fetch range | Direct hits per run |
|---|---|---|---|---|
| Linux x86_64, GCC 15.2, ccache 4.12.3, 4 jobs at nice 19 | 11.20, 13.36, 13.05, 13.35, 13.74 | 13.35 s | 0.97–1.10 s | 1,055/1,055 |
| M5 Max, Apple clang 21, ccache 4.14.4, 12 jobs | 16.34, 16.54, 9.39, 9.00, 9.42 | 9.42 s | 0.68–1.22 s | 1,052/1,052 |

Single cold compiler baselines for `build` alone in the same session were
502.22 s on Linux and 88.34 s on the Mac. Those exclude initial downloads and
dependency preparation. CPU load at the start was 0.31 on 12 Linux cores
and 0.81 on 18 Mac cores (one-minute averages). These are shared machines.
Linux also ran off-screen checks during the final five runs. The warm path
still configures Meson, packs content and links the binaries. In a separate
Linux run Ninja took 3.85 s of a 9.01 s build, including 2.13 s for pak0.

I alternated PCH off/on five times before the final fetch optimization.
On Linux, after the first PCH population, both settings hit 100% but PCH
took 16.29 s (14.74–18.30) over the four warm runs. Off took 10.83 s
(10.77–14.36) over five. On macOS, PCH hit only 330/1,060 even on repeat
runs, taking 38.93 s (37.77–40.65) versus 9.93 s (7.99–10.12) with PCH off.
The cached build therefore disables PCH on both hosts.

Six shared Mac restages alternated stripped and original client, game and
renderer inputs. All three binaries were signed on every run, FirstStart's
mtime stayed fixed, and deep signature verification and `release_check` passed
inside the timed interval (median 0.73 s, range 0.72–1.02). Editing and then
restoring `release/ART.md` triggered two complete Swift builds.

### Audit contract (zero allowlist)

- `readelf -d` NEEDED (Linux) / `otool -L` (macOS) on `openQ4-client_<arch>`, `game_<arch>`, `renderer-mtl_<arch>`: 0 `libGL*`, `libOpenGL`, `libEGL`, `libGLX`, `libGLES`, `libvulkan`, `MoltenVK`, `ANGLE`, `libglmt`.
- `nm -D --undefined-only` / `nm -u` (non-empty symbol table required): 0 `SDL_GL_*`, `SDL_Vulkan_*`, `gl[A-Z]*`, `glX*`, `CGL*`, `NSOpenGL*`, `vk[A-Z]*`, `VK_*`, `_vk*`, `_VK*`, `Vk*`, `glmt_*`.
- `nm -D --defined-only` / `nm -gU` on `renderer-mtl_<arch>`: exports only `GetRenderAPI` and `openQ4_Mem_GetModuleStats`.
- `nm` defined symbols across all three binaries (non-empty symbol table required): 0 defined `gl[A-Z]*` symbols (renamed to `q4m_gl*`) and 0 `_vk`/`VK_`/`Vk`/`vk[A-Z]*` symbols.
- `strings` across all three binaries: 0 `newLibraryWithSource`, `MTLCompileOptions`, or `newCommandQueueWithMaxCommandBufferCount`.
- `ninja -t deps`: 0 matches for `glew`, `GL/`, `glext`, `glcorearb`, `wglext`, `SDL_opengl`, `SDL_vulkan`, `vulkan/`, `volk`, `vk_mem_alloc`, `MoltenVK`, `OpenGL.framework`, `/glmt` across all targets.
- `git ls-files`: 0 `*.pk4`, `*.vfp`, `*.map`, `*.proc`.

## Extended stability soak (`soak-long`)

`scripts/q4-metal.zsh soak-long` runs one continuous headless client process across chunked
40-cycle `.cfg` files (avoiding id Tech 4's 64 KB `idCmdSystemLocal::InsertText` command buffer
limit), cycling all 9 synthetic 3D scenes (`q4mTestScene 0..8`), shadow toggles, gamma sweeps,
2D/GUI frames under `com_maxfps 0` + `com_hiddenWindowCap 0` + `r_swapInterval 0`, and
periodic `vid_restart` calls while sampling process RSS at 1 Hz.

### Verified Linux extended soak (Linux x86_64, 2026-12-10 04:34-04:37 CET)

- Host: Linux x86_64 (`12` logical CPUs, load average `1.05, 1.27, 1.35`, throttled with `nice -n 19`).
- Command: `nice -n 19 zsh scripts/q4-metal.zsh soak-long --minutes 3 --frames 250000 --restarts 50` (multi-minute high-frame-count gate rather than blocking 2 idle wall-clock hours; `soak-long --minutes 120` has no cycle cap for unattended overnight runs).
- Result: **PASS** (`work/q4m/logs/soak-long-summary.json`).
  - Elapsed wall time: `185.06 s` (3m 5s), `1,389` cycles.
  - Frames rendered: `254,317` (`58,341` 3D views, `58,338` stencil shadow passes, `300,024` lighting interactions, `50` `vid_restart`s).
  - Memory (185 1 Hz RSS samples): baseline `756.8 MiB` (`774,920 KiB`), final `758.8 MiB` (`777,044 KiB`), peak `807.9 MiB` (`827,284 KiB`), drift `0.274%` (threshold `<= 5.0%`).
  - Validation: `errors=0`, `unknown_format=0`, `upload_mismatch=0`, `prog_skip=0`, `check-q4m-shaders (keys): total=32 covered=32 unknown=0`, `../shared/applauncher/flipread.py --window 200` ok.

### Verified macOS off-screen extended soak (Apple M5 Max, 2026-12-10 07:28-07:35 CET)

- Host: Apple M5 Max (`18` cores), macOS `27.2.1` (`26B131`), off-screen Metal 3 (`Q4M_OFFSCREEN=1`, `SDL_VIDEODRIVER=dummy`, `SDL_AUDIODRIVER=dummy`, no visible windows).
- Command: `Q4M_WORK=/tmp/q4m-mac-work scripts/q4-metal.zsh soak-long --minutes 5 --frames 25000 --restarts 25` (holding `/tmp/quake-on-mac.build.lock`, calibrated at `0.035s/cycle` after 64-cycle warmup probe).
- Result: **PASS** (`/tmp/q4m-mac-work/logs/soak-long-summary.json`).
  - Elapsed wall time: `441.26 s` (7m 21s), `8,899` cycles.
  - Frames rendered: `1,628,579` across all 9 3D test scenes, shadow toggles, gamma sweeps, and `25` `vid_restart`s (`26` clean shutdowns).
  - GPU allocations: `alloc_baseline_bytes = 1,769,472`, `alloc_final_bytes = 1,769,472`, drift `0.0%`.
  - Process RSS (`438` 1 Hz samples): baseline `983.6 MiB` (`1,007,216 KiB`), final `989.1 MiB` (`1,012,880 KiB`), peak `996.8 MiB` (`1,020,688 KiB`), drift `0.562%` (threshold `<= 5.0%`).
  - Validation: `pso_after_frame1=0`, `prog_skip=0`, `presenter_threads=0`, `check-q4m-shaders (keys): total=33 covered=33 unknown=0`.

## 4K A/B benchmark vs MoltenVK (`scripts/q4-metal.zsh ab`)

`scripts/q4-metal.zsh ab` checks that no game or Wine process is running on macOS, then runs 5
interleaved rounds (`metal`, `vulkan`, `metal`, `vulkan`, ...) at matched pixel resolution
(`r_mode -1`, `r_fullscreen 0`, `r_hiddenWindow 1`, `r_postAA 0`, `r_multiSamples 0`,
`com_hiddenWindowCap 0`, `com_maxfps 0`, `r_swapInterval 0`, `r_rendererMetrics 1`,
`r_rendererGpuTimers 1`) comparing:

- Native Metal 3: `build/darwin-arm64/openQ4-client_arm64` + `renderer-mtl_arm64.dylib` (`r_renderApi metal`, `SDL_VIDEODRIVER=dummy`, `Q4M_OFFSCREEN=WxH`, `Q4M_STATS=100`; `Q4M_DEBUG` and `Q4M_FLIP_TRACE` are kept off during timed rounds).
- Upstream MoltenVK: clean unpatched `9453fe45` + `renderer-vk_arm64.dylib` + pinned Khronos MoltenVK v1.4.1 (`prepare_macos_moltenvk.sh`) built strictly inside `$Q4M_WORK/ab/{vk-src,vk-deps,vk-build}` (`r_renderApi vulkan`, `r_vkHiddenWindowPresent 0`), never modifying `build/darwin-arm64` or `Quake 4 Native.app`. Note: upstream MoltenVK requires Cocoa SDL3 to create its hidden window (`r_hiddenWindow 1`), where macOS `SDL_GetDisplayUsableBounds` clamps a decorated hidden window on a 4K Retina display (`1920x1080` logical @ `2.0x`) to `3840x2036` pixels (minus 62 pt menu bar + title bar). Matched headless A/B therefore runs at `3840x2036` (`MODE: -1, 3840 x 2036` verified on every round), paired with a full `3840x2160` Metal-only off-screen run.

Every run is vetted against the benchmark checklist:
- Matched pinned commit (`9453fe45`), release buildtype, pixel resolution (`MODE: -1, W x H` from `gfxInfo` required on every round), and cvars (`r_postAA 0`, `r_multiSamples 0`, `screenFraction=100%`, `11 draws/frame` verified in both logs).
- Same post-warmup measurement source on both sides: primary CPU span rate (`1e6 / mean(cpuUs)` from `BeginFrame` to `CompleteBackEndFrame`), CPU p50, and CPU p99 come from `rendererBenchmarkCapture`'s `ab_trace.csv` on both Metal and Vulkan (failing if any timed round has `csv_cpu_samples == 0`). Metal's delivered wall-clock FPS is reported separately from `Q4M_STATS` (`ab_trace.csv` does not emit a wall-clock frame-to-frame rate for Vulkan). GPU avg/p99 come from `Q4M_STATS` (`MTLCommandBuffer` GPU timestamps) on Metal and `VK_GpuFrameTiming` (`ab_trace.csv`) on Vulkan, labelled separately in the report.
- Same workload on both sides (zero-retail `fixture:testGUI(guis/q4m_test.gui)`, 11 2D GUI draws/frame; retail `pak001.pk4` was not installed on the test Mac).
- Non-zero exit codes, missing/mismatched resolutions, zero CSV samples, and `pso_after_frame1 != 0` fail the run.
- Reports median and min..max range across the 5 interleaved rounds, plus a separate off-screen `com_maxfps 240` (`r_swapInterval 0`) Metal GPU-completion check (`>7.5 ms` completion share `<= 1.0%`). Because off-screen `Q4M_OFFSCREEN=WxH` records command-buffer GPU completion rather than `CAMetalLayer` presentation timestamps, true display-flip `held <= 1%` is verified in the on-screen runbook below.

### Verified Apple M5 Max A/B results (2026-12-10 07:24 CET)

- Host: Apple M5 Max (`18` cores), macOS `27.2.1` (`26B131`), load averages `2.28 2.32 2.38` (`3840x2036`) and `2.88 2.47 2.43` (`3840x2160`).
- Workload: `fixture:testGUI(guis/q4m_test.gui)` (`11` draws/frame, `screenFraction=100%`, `PostAA=0`, `MSAA=0`), `5` interleaved rounds x `300` measured frames (`256` post-warmup `ab_trace.csv` samples/round).
- Verdict & limiter disclosure: **Single-core CPU-submission limited** on this 11-draw 4K GUI workload (separate `/usr/bin/time -p` 2000-frame sample including engine startup: Metal `1.05s` real / `1.14s` user / `0.30s` sys vs MoltenVK `1.40s` real / `1.26s` user / `0.43s` sys). GPU execution time is matched (`0.24 ms` Metal vs `0.22 ms` MoltenVK on the same M5 Max GPU). The `1.98x` renderer CPU span rate (`9453.47` vs `4770.96` frames/s equivalent from `1e6 / mean(cpuUs)`) and `2.0x` lower CPU p50 (`0.10 ms` vs `0.20 ms`) reflect both MoltenVK translation overhead (`vkQueueSubmit`/descriptor/render-pass translation) and the headless presentation-path asymmetry (`Q4M_OFFSCREEN=3840x2036` off-screen `MTLTexture` on Metal vs Cocoa hidden-window `CAMetalLayer` swapchain acquire/present required by unpatched upstream Vulkan). This is a 4K CPU-submit + render-target microbenchmark, not a retail 3D combat map measurement.

| Metric (`3840x2036` matched, 5 interleaved rounds, `com_maxfps 0`, 07:24:27 CET) | Native Metal 3 (`r_renderApi metal`) | MoltenVK (`r_renderApi vulkan`, `9453fe45` + MoltenVK 1.4.1) |
|---|---|---|
| Renderer CPU span rate (`ab_trace.csv` `1e6 / mean(cpuUs)`, median, min..max) | `9453.47` (`9414.88..9605.28`) | `4770.96` (`3666.94..4842.25`) |
| CPU p50 (`ab_trace.csv`, ms) | `0.10` (`0.10..0.10`) | `0.20` (`0.20..0.25`) |
| CPU p99 (`ab_trace.csv`, ms) | `0.22` (`0.17..0.24`) | `0.56` (`0.42..0.80`) |
| GPU avg (Metal `Q4M_STATS` vs Vulkan `VK_GpuFrameTiming`, ms) | `0.24` (`0.23..0.24`) | `0.22` (`0.22..0.28`) |
| GPU p99 (Metal `Q4M_STATS` vs Vulkan `VK_GpuFrameTiming`, ms) | `0.74` (`0.71..0.78`) | `0.57` (`0.46..0.83`) |
| Metal `Q4M_STATS` wall-clock FPS (100-frame window) | `8760.90` (`8472.80..8879.90`) | n/a |
| Metal off-screen GPU completion p50 / p99 (ms, not display flip) | `0.31` (`0.30..0.31`) / `0.87` (`0.79..0.94`) | n/a |
| `pso_after_frame1` / `prog_skip` | `0` / `0` | n/a |
| Off-screen capped `com_maxfps 240` (`>7.5 ms` GPU completion share) | `paced_fps=240.0`, `cpu_p50=0.128 ms`, `over_7.5ms=0.1%`, `pso_after_frame1=0` | n/a |

Full 4K (`3840x2160`, 8.29 MP) Metal-only off-screen check (5 rounds x 300 frames, `com_maxfps 0`, 07:24:43 CET):
- `ab_trace.csv` renderer CPU span rate (`1e6 / mean(cpuUs)`): `8833.37` (`8761.42..8897.23`), CPU p50 `0.11 ms` (`0.11..0.11`), CPU p99 `0.23 ms` (`0.19..0.23`).
- `Q4M_STATS` wall FPS: `8263.30` (`8136.50..8317.00`), GPU avg `0.26 ms` (`0.25..0.26`), GPU p99 `0.78 ms` (`0.56..0.83`), off-screen GPU completion p50/p99 `0.33 ms / 0.90 ms`, `pso_after_frame1=0`, `prog_skip=0`.
- Off-screen capped `com_maxfps 240`: `paced_fps=240.0`, `cpu_p50=0.127 ms`, `over_7.5ms=0.2%`, `pso_after_frame1=0`.

## Verified macOS catch-up summary (#107-#110, 2026-12-10 07:00-07:36 CET)

Executed off-screen on an Apple M5 Max (macOS `27.2.1` `26B131`) inside
`/tmp/q4m-mac-check` with `Q4M_WORK=/tmp/q4m-mac-work` (zero game/Wine processes running, zero visible windows):

- **Build & zero-GL/VK audit**: `fetch`, `deps`, `build` (0 warnings on `q4mtl/`), `audit` (`otool -L`, `nm -u`, `nm -gU`, `nm -m/-U`, `LC_RPATH`, `strings`, `ninja -t deps`, `SDL_build_config.h`, `git ls-files`: 0 GL/Vulkan/MoltenVK/ANGLE/`libglmt`/runtime-compile), `shadercheck` (`50` functions, `3233` pipelines linked on M5 Max, `refl_checks=7269`, `dss=30`, `metallib=292,712` bytes, `0` failures).
- **Metal validation (`MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1`)**:
  - `smoke`: `metal` (`pso_after_frame1=0`, `presenter_threads=0`, `flipread --window 50` ok), `best` ok, `gl` clean fatal with no config rewrite.
  - `shot`: all `30` PNGs verified (`0` Metal validation errors, `pso_after_frame1=0`, keylogs `33/33` and `10/10`), including Scene 4 fog gradient (`delta=57.2`, blend light `diff=0.197`), Scene 5 direct mirror (`diff=0.189`, `sym_corr=0.8693`), Scene 6 full (`diff=0.100`) and cropped-viewport (`diff=0.120`) soft-particle `Depth32Float_Stencil8` blit + `depth2d<float>`, Scene 7 remote camera + `mirrorRenderMap` + `_currentRender` + `portalSky` (`diff=0.726`), Scene 8 per-quad material programs (`heatHaze diff=0.712`, `glass diff=0.905`, `bumpyEnv diff=1.000`, `monochrome diff=1.000`), and `r_gamma` (`0.8`/`1.0`/`1.4`) bit-exact match between `Q4M_INPLACE_GAMMA=1` tile and `0` fallback (`mae=0.0000`, `psnr=inf`, `corr=1.0000`).
  - `soak` (20x `vid_restart`): `21` shutdowns, `presenter_threads=0`, `pso_after_frame1=0`, `alloc_bytes=1,769,472` (`drift=0.00%`), `flipread` ok.
- **App bundle (`Quake 4 Native.app`)**: staged cleanly at `/tmp/q4m-mac-work/Quake 4 Native.app` (`Q4M_BUNDLE=shared`, zero build-host paths in `launcher.conf`). Verified `codesign --verify --deep --strict` (valid on disk + satisfies Designated Requirement), `plutil -lint` OK, `release_check` OK, all 7 arm64 Mach-O binaries audited with zero GL/Vulkan/MoltenVK/ANGLE/`libglmt`, and macOS BSD `test-q4-native-bundle.zsh` (`63` checks, `0` failures).
- **`MTLBinaryArchive` persistence**: verified cold (`archive=saved`), warm (`archive=hit`), and disabled (`Q4M_BINARY_ARCHIVE=0` -> `archive=off`) startup with `built=1364`, `pso_after_frame1=0`, `presenter_threads=0`.
- **Retail `q4base` `arbscan`**: inspected native macOS Steam (`~/Library/Application Support/Steam`, `Steam.AppBundle`, `libraryfolders.vdf`), CrossOver bottles, and `Quakes on Mac`; retail Quake 4 (`app_2210` / `pak001.pk4`) was not installed on that test host yet. `arbscan` passed on self-test, synthetic fixture (`4/4` ARB), and openQ4 `pak0` (`6/6`, `skipped_large=0`). Retail `.vfp` hash table population was completed in the follow-up scan below.
- **Real macOS bugs fixed during #129 catch-up**:
  - `q4m_pipeline.mm`: skip `MTLBinaryArchive` whenever `MTL_SHADER_VALIDATION` is active (prevents `SIGSEGV` in Apple's `-[_MTLBinaryArchive getScriptsWithAIRNTObject:]` when `MTLGPUDebugDevice` opens a non-validation archive, and avoids writing validation-instrumented shaders into the production cache).
  - `q4m_abi.h`, `q4m_module.cpp`, `q4m_glimp.cpp`: added `Q4M_OFFSCREEN=WxH` support so headless Metal renders at exact requested pixel resolutions (including 4K `3840x2036` and `3840x2160`).
  - `q4m_testscene.cpp`, `q4mfixture.cpp`, `scripts/q4-metal.zsh`: fixed Scene 4 fog lighting contrast, added `{ blend gl_zero, gl_one; map _white }` so `q4m/mirror_clean` draws in Scene 5, added cropped-viewport Scene 6 PNG verification, fixed Scene 8 `nohaze` ablation (`r_skipPostProcess 1`) and fallback gamma `r_shadows 1` parity, fixed `ab` `csv_cpu_samples == 0` guard + Vulkan SDL3 header copy + self-symlink guard + Retina logical/pixel sizing + matched `r_postAA 0`/`r_multiSamples 0`, and widened `soak-long` calibration probe to 64 cycles for Apple Silicon DVFS ramp.
  - `scripts/test-q4-native-bundle.zsh`: preserved caller's `Q4M_WORK` before sandboxing env so external work dirs work cleanly.

## Retail `q4base` `arbscan` coverage (#131, read-only)

Scanned against retail Steam `q4base` (`25` core paks + `q4cmp_pak001.pk4` + `zpak_english*.pk4`, `decl_files=99`, `glprogs=54`, `skipped_large=0`, `programs=23`, `covered=23`, `uncovered=0`). Only program names, reference counts, mapped families, and SHA-256 digests are recorded; no retail source text is stored.

| Kind | Program | Refs | Status | Family | SHA-256 |
|---|---|---:|---|---|---|
| ARB | `arbfp1_glass.cg` | 1 | covered | `REFRACTIVE_GLASS` | `-` |
| ARB | `bumpyenvironment.vfp` | 6 | covered | `BUMPY_ENVIRONMENT` | `837b014cb13cc3d9681d4543be10a94b3340cf485162b4d70b6b4ae814da47bc` |
| ARB | `heathaze.vfp` | 16 | covered | `HEAT_HAZE` | `df7dcbfbefee4c71b3995e1117a92d1a04176257ced601a3c8a7f716d744c392` |
| ARB | `heathazegraywithmask.vfp` | 2 | covered | `HEAT_HAZE_GRAY_WITH_MASK` | `-` |
| ARB | `heathazewithmask.vfp` | 18 | covered | `HEAT_HAZE_WITH_MASK` | `0b4ef3a9537ebb0b19a7fc6cfefec56b4158f47a75798be2d1efef3c75ad9853` |
| ARB | `heathazewithmaskandvertex.vfp` | 1 | covered | `HEAT_HAZE_WITH_MASK_VERTEX` | `-` |
| ARB | `monochrome.vfp` | 2 | covered | `MONOCHROME` | `-` |
| ARB | `nvfp20_glass.cg` | 2 | covered | `REFRACTIVE_GLASS` | `-` |
| GLSL | `glsl/al.glsl` | 1 | covered | `AL` | `-` |
| GLSL | `glsl/blur.glsl` | 1 | covered | `BLUR` | `-` |
| GLSL | `glsl/customlit.glsl` | 1 | covered | `CUSTOM_LIT` | `-` |
| GLSL | `glsl/depthtexture.glsl` | 1 | covered | `DEPTH_TEXTURE` | `-` |
| GLSL | `glsl/depthtexture2.glsl` | 1 | covered | `DEPTH_TEXTURE2` | `-` |
| GLSL | `glsl/displacement.glsl` | 13 | covered | `DISPLACEMENT` | `a5a8214e6fc0d115a25dc60f79a291f8e2708a6fdf0586cd37c7c1b51bcefa0f:adb14ade8b91739e85238596bbc7ab732a1935db226d8ad06221b510f18fdaf0` |
| GLSL | `glsl/displacement2.glsl` | 3 | covered | `DISPLACEMENT2` | `-` |
| GLSL | `glsl/displacementcube.glsl` | 4 | covered | `DISPLACEMENT_CUBE` | `583f851ea90020613717a219319798c6a62e5be1f0c4c86e4e4aa9dfeda6683f:f6b0624985a7fc6169c21f83cecd0252c390c38e948e92fa130d87e9329b8160` |
| GLSL | `glsl/displacementtwostage.glsl` | 1 | covered | `DISPLACEMENT_TWO_STAGE` | `-` |
| GLSL | `glsl/ghostpulling.glsl` | 1 | covered | `GHOST_PULLING` | `-` |
| GLSL | `glsl/medlabs.glsl` | 1 | covered | `MEDLABS` | `-` |
| GLSL | `glsl/multiplyblend.glsl` | 3 | covered | `MULTIPLY_BLEND` | `38c85930dae950ab5610b00198d851b952d80100406b38c9bc0f344ae03753cd:0a706a9a25e8b5558dd3d50d98db39348907d34d5e64f10fa5380783f25938a1` |
| GLSL | `glsl/parallaxbump.glsl` | 1 | covered | `PARALLAX_BUMP` | `-` |
| GLSL | `glsl/sniperstretch2.glsl` | 1 | covered | `SNIPER_STRETCH2` | `fe6410abb7f9ef224b6cc7c2dc51e5ab3be679b50c0c8f38c5de0bf27fef9f9c:bb04f74d50eed8f64d18f4382ec122bf360a31a323e95b194417db4c237e2fd1` |
| GLSL | `glsl/water.glsl` | 1 | covered | `WATER` | `-` |

A `-` in the `SHA-256` column means the program is referenced in material declarations without a matching source file (or GLSL vertex/fragment pair) in the scanned paks and resolves via canonical name or built-in default.

The three retail `.vfp` SHA-256 digests (`bumpyEnvironment.vfp`, `heatHaze.vfp`, `heatHazeWithMask.vfp`) are also registered in `k_q4m_arb_hash_signatures` (`q4mtl/q4m_programs.cpp`) so renamed copies resolve cleanly by content hash.

## Live play runbook

### First fullscreen launch

1. Build the bundle (if not already staged):
   ```zsh
   scripts/q4-metal.zsh fetch && scripts/q4-metal.zsh deps && scripts/q4-metal.zsh build && scripts/q4-metal.zsh bundle
   ```
2. Launch via `open -n -a` so macOS Game Mode engages through `Contents/MacOS/launch`:
   ```zsh
   scripts/q4-metal.zsh play
   ```
   (`open -n -a "work/q4m/Quake 4 Native.app"`).
3. In the `FirstStart` window:
   - Confirm your retail Quake 4 data source (macOS Steam `app_2210` depot, existing CrossOver/Quakes bottle, or manual `q4base` folder containing `pak001.pk4` through `pak022.pk4` plus a base language archive such as `zpak_english.pk4`).
   - Optionally import an existing `Quake4Config.cfg` (never auto-imported without opt-in).
   - Pick your FPS cap (default `240`; options `Config`, `125`, `240`, `Uncapped`) and optional Metal Performance HUD toggle.
4. Click Play. The launcher starts `openQ4-client_arm64` in native fullscreen at display pixels (`+set r_renderApi metal +set r_swapInterval 0 +set r_fullscreen 1 +set r_mode -2`) with `Q4M_PRESENT=async`.

### Short on-screen 20x `vid_restart` and capped display-flip verification (#117 follow-up)

Once you are ready to approve a short visible-window check on the Mac, run three brief on-screen
checks to verify live `CAMetalLayer` presentation, async presenter thread teardown
(`presenter_threads=0`), `pso_after_frame1=0`, `alloc_bytes` drift `<= 5%`, and real display-flip
pacing (`held <= 1.0%` at `com_maxfps 240`, `r_swapInterval 0`):

```zsh
# A. Default async presentation 20x vid_restart (r_swapInterval 0, Q4M_PRESENT=async)
Q4M_PRESENT=async Q4M_STATS=100 Q4M_DEBUG=1 Q4M_FLIP_TRACE=/tmp/q4m-onscreen-async.trace \
  work/q4m/build/darwin-arm64/openQ4-client_arm64 \
  +set fs_basepath work/q4m/fixture +set fs_savepath /tmp/q4m-onscreen-async \
  +set fs_validateOfficialPaks 0 +set g_allowAssetlessStartup 1 \
  +set r_renderApi metal +set r_fullscreen 0 +set r_mode -1 +set r_customWidth 640 +set r_customHeight 360 \
  +set r_swapInterval 0 +set com_skipIntroVideos 1 +set s_noSound 1 +exec q4m_soak.cfg \
  >/tmp/q4m-onscreen-async.log 2>&1

# B. Vsync presentation 20x vid_restart (r_swapInterval 1)
Q4M_PRESENT=async Q4M_STATS=100 Q4M_DEBUG=1 Q4M_FLIP_TRACE=/tmp/q4m-onscreen-vsync.trace \
  work/q4m/build/darwin-arm64/openQ4-client_arm64 \
  +set fs_basepath work/q4m/fixture +set fs_savepath /tmp/q4m-onscreen-vsync \
  +set fs_validateOfficialPaks 0 +set g_allowAssetlessStartup 1 \
  +set r_renderApi metal +set r_fullscreen 0 +set r_mode -1 +set r_customWidth 640 +set r_customHeight 360 \
  +set r_swapInterval 1 +set com_skipIntroVideos 1 +set s_noSound 1 +exec q4m_soak.cfg \
  >/tmp/q4m-onscreen-vsync.log 2>&1

# C. Short on-screen capped display-flip check (com_maxfps 240, r_swapInterval 0, held <= 1.0%)
mkdir -p /tmp/q4m-onscreen-cap/q4base /tmp/q4m-onscreen-cap/baseoq4
printf 'testGUI guis/q4m_test.gui\nwait 120\nwait 1200\nquit\n' | tee /tmp/q4m-onscreen-cap/q4base/cap240.cfg >/tmp/q4m-onscreen-cap/baseoq4/cap240.cfg
Q4M_PRESENT=async Q4M_STATS=240 Q4M_FLIP_TRACE=/tmp/q4m-onscreen-cap240.trace \
  work/q4m/build/darwin-arm64/openQ4-client_arm64 \
  +set fs_basepath work/q4m/fixture +set fs_savepath /tmp/q4m-onscreen-cap \
  +set fs_validateOfficialPaks 0 +set g_allowAssetlessStartup 1 \
  +set r_renderApi metal +set r_fullscreen 1 +set r_mode -2 \
  +set com_maxfps 240 +set r_swapInterval 0 +set com_skipIntroVideos 1 +set s_noSound 1 \
  +exec cap240.cfg >/tmp/q4m-onscreen-cap240.log 2>&1

# Verify >= 21 clean shutdowns, zero leaked presenter threads, zero post-frame-1 PSO builds, and held <= 1%
grep -E '^q4m: shutdown ' /tmp/q4m-onscreen-async.log /tmp/q4m-onscreen-vsync.log /tmp/q4m-onscreen-cap240.log
python3 ../shared/applauncher/flipread.py /tmp/q4m-onscreen-cap240.trace --window 240
```

Expected: every `q4m: shutdown` line reports `pso_after_frame1=0`, `prog_skip=0`, and
`presenter_threads=0`, `alloc_bytes` drift is `<= 5%` across the 20 restarts, and `flipread.py`
on `/tmp/q4m-onscreen-cap240.trace` reports `held <= 1.0%`.

### Troubleshooting and diagnostics

- Inspect status and logs: `scripts/q4-metal.zsh status` and `scripts/q4-metal.zsh logs`.
- Stop a running client: `scripts/q4-metal.zsh stop`.
- Capture frame pacing telemetry during play: launch with `Q4M_STATS=240 Q4M_FLIP_TRACE=/tmp/q4m.trace` and inspect with `python3 ../shared/applauncher/flipread.py /tmp/q4m.trace --window 240`.
- Isolate driver/cache issues: set `Q4M_BINARY_ARCHIVE=0` (bypass cached PSO archive) or `Q4M_INPLACE_GAMMA=0` (force fallback colour-mapping pass).

## Known upstream test notes

- `0006-policy-tests-fork.patch` excludes upstream's two anti-native-Metal policy tests (`macos_native_backend_containment.py`, `macos_moltenvk_policy.py`) from `tools/validation/openq4_validate.py` and updates the six Vulkan source-contract tests for `OPENQ4_RENDERER_NONGL_MODULE` / `R_BACKEND_HOOK`. `renderer_vulkan_static_geometry.py` has a pre-existing upstream C++ assertion failure on unpatched pinned `9453fe45` (`VK_StaticGeo_InteractionIndexOffset`).
- `0007-retained-4k-perf.patch` adds `CanSoftenBackdrop()` to `src/ui/retained/Runtime.h` and `src/ui/RetainedUI.cpp`, skips allocating/clearing unused 4K backdrop layers when blur is unavailable (preserving `streak > 0`, `fault`, `death`, and `wake` paths), defers layer target clears until first draw (clearing both pending and directly bound un-cleared layers in `PrepareDrawTarget()`), and scales the 4K RetainedUI layer pool budget (`clamp(40 * viewport, 256 MiB, 1536 MiB)`) and cache limit (`32` within the 48-slot pool) so `weapon_wheel_marine.rui` stops evicting and re-rendering layers every frame at 4K without unbounded memory growth at 5K/6K.
- `0008-proto285-browser-connect.patch` intentionally reverses upstream's protocol `2.85` refusal so `openQ4-client` lists and connects to retail `1.4.2` servers; upstream `tools/tests/network_security.py` (`_validate_retail_protocol_refusal`) and `tools/tests/mp_retail_protocol_smoke.py` assert that old refusal and no longer apply unchanged. Typed `connect` commands wait one `getInfo` round trip before sending the first `challenge` so `2.85` servers always receive a 5-byte `challenge` and `2.43` servers always receive a 4-byte `challenge` (server-browser joins skip the probe).
- `0012-proto285-game-live.patch` wires live `retail285` connections into the game module (`ClientReadSnapshot`/`ClientApplySnapshot`/`ClientProcessReliableMessage`/`ClientPrediction` at server `si_fps`), adds bidirectional decl remapping (`BuildDeclRemapForGame` + `ReverseDeclIndex`), formats `1.4.2` C→S game reliables, and suppresses `openQ4`-only reliables (`> 38`) and physics extensions while preserving `GAME_API_VERSION = 66` and `openQ4` `2.43`/SP/demo behavior. See [`docs/q4-proto285.md`](q4-proto285.md).

## 4K Performance Profiling & Fixes (#141)

### Root causes isolated at 3840x2160

1. **Pre-frame upload queue drain (`q4m_buffers.mm`):** `q4m_buffers_begin_slot` called `q4m_buffers_flush_uploads(YES)` (`waitUntilCompleted`) whenever pre-frame RetainedUI atlas uploads touched the active frame's staging buffer (`42` in-map / `49` total `waitUntilCompleted` stalls on `A2`). Separating texture uploads onto a dedicated 4-slot `8 MiB` upload staging ring (`Q4M_UPLOAD_SLOTS = 4`) synchronized via `MTLEvent` eliminates `waitUntilCompleted` stalls on frame start (`up_wait=0`).
2. **4K RetainedUI layer cache thrash and unused backdrop layers (`0007-retained-4k-perf.patch`):** At 4K (`31.64 MiB` per RGBA8 layer), openQ4's `256 MiB` pool cap and `LayerCacheLimit() <= 8` cap forced `weapon_wheel_marine.rui` (23+ translucent layers) to evict and re-render uncached 4K layers every frame (`1,920` encoders/60f at `aa=0`, `3,000` encoders/60f at `aa=1`), while `view_effects.rui` recorded and replayed an unsupported 4K blur backdrop every frame (`120` fallbacks per 120 settled frames). Scaling the budget (`clamp(40 * viewport, 256 MiB, 1536 MiB)`), raising the cache cap to `32`, skipping unsupported blur backdrop recording in traversal (`backdrop_fallbacks` drops to `0` during settled replay because no backdrop command is recorded into `frameCommands`, while traversal still counts the initial fallback), and deferring layer clears until first draw cut render encoders by `-75.0%` (`A1`) / `-72.0%` (`A2`), raised `cached_layers_mean` (`14.0 -> 27.0`), and cut settled RetainedUI draws (`166 -> 140`) and vertices (`190,896 -> 141,199`).
3. **Attachment load/store bandwidth and empty render segments (`q4m_encode.mm`, `q4m_rendertarget.mm`, `q4m_null.cpp`):** A backward per-frame liveness pass (`q4m_build_segment_plans`) assigns `MTLStoreActionDontCare` / `MTLLoadActionDontCare` to unread depth/stencil/MSAA attachments (preserving all attachments on mid-frame `ReadPixels` flushes where `advanceSlot == NO`) and skips encoding empty segments (`has_draws == 0 && clear_mask == 0`). Under `r_postAA=1` (`A2`, `B2`), this skips `120` empty render encoders/60f (`2.0/frame`) and converts `660..678` attachment stores/60f (`11.0..11.3/frame`) to `DontCare`. All four MSAA 4x colour/depth store-and-resolve paths are gated in `scripts/q4-metal.zsh shot` (`shot-msaa4`, Scenes 6–8, `MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1`).
4. **Redundant 4K copies, unpaired copy splits, and soft-particle early-Z (`q4m_cmdlist.cpp`, `q4m_rendertarget.mm`, `q4m_softparticle.metal`):** Clean-depth / clean-color capture tracking eliminates redundant pass-2 4K depth copies (`77.3 -> 60.0` per 60f, `-22.4%` in `B1`/`B2`), paired color+depth copies coalesce into one blit encoder (`Q4M_MAX_SEG_COPIES = 2`, cutting `~17` split encoders/60f), heat-haze `_currentRender` captures bound to the unioned scissor rect with a `6% + 8 px` margin when `<75%` of the viewport (falling back to full-frame above 75%), and `softparticle_fs` uses `[[early_fragment_tests]]`, returns `float4(0.0f)` instead of `discard_fragment()` (soft particles only use `ALPHA` or `ADD` blend with `GLS_DEPTHMASK`), and checks `alpha` for alpha-blended smoke corners before sampling the 4K depth buffer.

### Measured 4K A/B benchmarks (Apple M5 Max, macOS 27.2.1, off-screen `3840x2160`)

Timing measured `2026-12-10T14:46:18Z` to `14:50:23Z` on an idle Apple M5 Max (18 CPU, 36 GB, macOS 27.2.1, load avg `2.44 -> 2.02`), comparing untouched baseline (`88b5ec1`, `-O3`) against the final build (`-O3`) across **5 alternating rounds** (`base, new` on odd rounds; `new, base` on even rounds) on retail `mp/q4dm1` (`Q4M_OFFSCREEN=3840x2160`, `SDL_VIDEODRIVER=dummy`, `r_swapInterval 0`, `com_maxfps 1000`, `r_softParticles 1`, `r_multiSamples 0`, `ui_retained 1`, `ui_retainedOpaqueBacking 0`). Baseline render-encoder (`segs`), copy (`copy_c`/`copy_d`), and `up_wait` counts were measured in a separate read-only instrumented `88b5ec1` pass (not used for timing). All runs reported `pso_after_frame1=0`, `prog_skip=0`, and `up_wait=0` on the new build.

| Scenario (4K `3840x2160`, 5 alternating rounds) | Metric | Baseline median [min..max] | New median [min..max] | Delta |
|---|---|---:|---:|---:|
| **A0: Idle `q4dm1`** (`r_postAA=0, r_shadows=0`) | FPS (capped 1000) | 999.6 [980.6..1000.9] | 999.5 [998.2..1000.6] | -0.0% |
| | GPU avg / p99 | 0.98 / 1.12 ms | 0.93 / 1.56 ms | -5.1% / +40.0% |
| | CPU frame p50 / Retained CPU p50 | 1.00 / 0.09 ms | 1.00 / 0.08 ms | 0.0% / -6.3% |
| | Draws / Encoders (`segs`) / `copy_c` / `copy_d` (60f) | 37,140 / 120 / 0 / 60 | 37,140 / 120 / 0 / 60 (`dc=180, uw=0`) | 0% / 0% / 0% / 0% |
| **A1: 10-weapon wheel** (`r_postAA=0, r_shadows=0`, animating) | FPS | 241.7 [190.9..268.9] | 287.9 [281.0..302.0] | **+19.1%** |
| | GPU avg / Flip p99 | 2.30 / 4.47 ms | 1.42 / 3.07 ms | **-38.3% / -31.3%** |
| **A1: 10-weapon wheel** (`r_postAA=0, r_shadows=0`, settled) | FPS | 584.1 [545.3..603.8] | 699.1 [554.2..704.8] | **+19.7%** |
| | GPU avg / p99 | 1.25 / 2.18 ms | 1.00 / 1.79 ms | **-19.9% / -17.9%** |
| | Flip p50 / p99 | 1.48 / 2.45 ms | 1.24 / 2.08 ms | **-16.4% / -15.2%** |
| | CPU frame p50 / Retained CPU p50 | 1.88 / 1.02 ms | 1.42 / 0.72 ms | **-24.5% / -29.5%** |
| | Draws / Encoders (`segs`) / `copy_d` / `up_wait` (60f) | 43,678 / 1,920 / 60 / 1 | 42,409 / 480 / 60 / 0 (`dc=180`) | **-2.9% / -75.0%** |
| **A2: 10-weapon wheel** (`r_postAA=1, r_shadows=1`, animating) | FPS | 229.0 [204.1..233.0] | 275.6 [243.0..285.4] | **+20.3%** |
| | GPU avg / Flip p99 | 2.27 / 3.88 ms | 1.93 / 3.49 ms | **-15.0% / -10.1%** |
| **A2: 10-weapon wheel** (`r_postAA=1, r_shadows=1`, settled) | FPS | 488.9 [485.9..532.7] | 598.6 [579.0..603.2] | **+22.4%** |
| | GPU avg / p99 | 2.28 / 3.69 ms | 1.80 / 2.85 ms | **-20.8% / -22.9%** |
| | Flip p50 / p99 | 2.30 / 3.95 ms | 1.82 / 3.08 ms | **-20.9% / -22.0%** |
| | CPU frame mean / p50 | 2.04 / 1.97 ms | 1.68 / 1.84 ms | **-17.7% / -6.4%** |
| | Draws / Encoders (`segs`) / `skip_segs` / `up_wait` (60f) | 46,009 / 3,000 / 0 / 42 | 44,399 / 840 / 120 / 0 (`dc=660`) | **-3.5% / -72.0%** |
| **B1: 6-FX rocket/grenade/napalm/DMG fight** (`r_postAA=0, r_shadows=0`, `com_fixedTic 1`) | FPS | 372.9 [357.0..394.1] | 413.5 [412.9..423.7] | **+10.9%** |
| | GPU avg / p99 | 3.84 / 6.14 ms | 3.45 / 5.87 ms | **-10.1% / -4.3%** |
| | Flip p50 / p99 | 7.24 / 12.06 ms | 6.56 / 10.25 ms | **-9.4% / -15.0%** |
| | CPU frame p50 / mean | 2.89 / 2.88 ms | 2.55 / 2.55 ms | **-11.7% / -11.3%** |
| | Draws / Encoders (`segs`) / `copy_c` / `copy_d` (60f) | 37,903 / 154.7 / 17.3 / 77.3 | 37,903 / 138.0 / 18.0 / 60.0 (`dc=198, uw=0`) | **0% / -10.8% / +4% / -22.4%** |
| **B2: 6-FX rocket/grenade/napalm/DMG fight** (`r_postAA=1, r_shadows=1`, `com_fixedTic 1`) | FPS | 319.5 [304.3..324.7] | 352.7 [335.1..360.8] | **+10.4%** |
| | GPU avg / p99 | 6.42 / 12.39 ms | 5.83 / 10.91 ms | **-9.1% / -12.0%** |
| | Flip p50 / p99 | 8.44 / 13.40 ms | 7.81 / 11.08 ms | **-7.4% / -17.4%** |
| | CPU frame p50 / mean | 3.28 / 3.29 ms | 3.00 / 3.00 ms | **-8.4% / -8.7%** |
| | Draws / Encoders (`segs`) / `skip_segs` / `copy_c` / `copy_d` (60f) | 39,854 / 634.7 / 0 / 17.3 / 77.3 | 39,867 / 498.0 / 120 / 18.0 / 60.0 (`dc=678, uw=0`) | **0% / -21.5% / +120 / -22.4%** |

Note on off-screen vs live on-screen measurements: `Q4M_OFFSCREEN=3840x2160` (`SDL_VIDEODRIVER=dummy`) isolates GPU and CPU rendering cost without live `CAMetalLayer` presentation or WindowServer compositing overhead, so the baseline animating weapon wheel runs at `241.7 fps` off-screen rather than the `~100 fps` (`9.94 ms`) observed live on screen; live on-screen confirmation on the restaged `/tmp/q4m-mac-work/Quake 4 Native.app` requires an interactive display run. Total GPU `alloc` increases by `+146.7 MB` (`1584.7 -> 1731.4 MB`, `+9.3%`) in `A1` with 27 cached 4K layers active under Apple Silicon lossless compression, and `alloc` increases by `+32.0 MB` (`+2.0%`) in `B1`/`B2` for the 4-slot `8 MiB` upload staging ring. Draw counts in `B1`/`B2` match baseline to `0.0%`, confirming full visual work runs in both builds; remaining Scenario B GPU time (`3.45 ms` at `aa=0`, `5.83 ms` at `aa=1`) is dominated by close-range 4K soft-particle overdraw and post-AA shading.

## 4K RetainedUI Pass Hoisting, Bounded Layers, Q4Max pmskins & Depth Invariance (#212)

### Changes

1. **Dependency-preserving off-screen pass hoisting and default-FB pass merging (`q4mtl/q4m_sched.h`, `q4m_encode.mm`):** `q4m_schedule_segments()` tracks exact texture RAW/WAR/WAW hazards across attachments, draws, copies (`_retainedBackdrop`, `_currentRender`, `_scratch`), hoisted uploads, and untracked handles, hoists independent off-screen layer render passes to the latest non-breaking default-FB boundary (so 3D world passes ending in `copy_d` stay first while trailing HUD composites still merge), and merges adjacent compatible default-FB segments into a single `MTLRenderCommandEncoder`.
2. **Tightly bounded RetainedUI layer targets & WAR-free slot reuse (`patches/openq4/0007-retained-4k-perf.patch`):** `Runtime.cpp` sizes non-backdrop, non-linear-mask RetainedUI layers to their clipped `ArtworkClip` bounding box (+1 px transparent border for `TR_CLAMP` safety, bucketed via `BucketLayerDim`) instead of allocating full 3840x2160 (33 MB) render targets, expands `LayerPool` to 96 lazy slots (leaving 64 transient slots beyond the 32-slot cache cap), prefers pool slots untouched in the current submission frame (`slot.frame != frame`) so independent HUD/UI layers do not create artificial WAR hazards on slot 1, falls back to the smallest free same-frame slot with `width >= targetW && height >= targetH` without resizing (and guards cache eviction via `EvictLayerCacheFor`), and clamps `CompositeLayer` quads to source bounds in `RetainedUI.cpp`.
3. **4K dynamic vertex/index ring sizing & transient overflow fallback (`q4mtl/q4m_device.mm`, `q4m_buffers.mm`, `q4m_encode.mm`, `q4m_present.mm`):** starts the per-slot dynamic ring at `64 MiB` at `>= 4K` (up from `16 MiB`) and allocates per-slot transient overflow buffers instead of dropping 2D geometry during startup warm-up, logging `ring_ovf=` in `q4m: stats`.
4. **Competitive combat hit-visibility toggles (`patches/openq4/0016-retained-ui-competitive-240.patch`):** defaults `g_doubleVision 0` in the `Q4Max 240 (Bots OK)` match profile and exposes **Double Vision** (`g_doubleVision`) and **Classic Dynamic Lights** (`g_classicDynamicLights`) in Settings -> Game (with all 12 localization files).
5. **Authentic Q4Max `pmskins`, refined fallback brightskin, and Metal depth invariance (`q4mtl/`, `patches/openq4/0016-retained-ui-competitive-240.patch`):**
   - Adds `Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA` (`MTLBlendFactorDestinationColor`, `MTLBlendFactorOneMinusSourceAlpha`) for Q4Max's `materials/pmskins.mtr` (exercised in Scene 9 `q4m/pmskin_blend` and verified by `q4mshadercheck` across all 5,048 pipelines).
   - Wires authentic user-owned `skins/pmskins/*` and `skins/multiplayer/helmet_mp_pm` in `Player.cpp` when `brightSkinStrength > 0` and Q4Max paks are mounted (zero Q4Max assets in repo), guards `Player_ClearQ4MaxPMSkin` with `Player_IsQ4MaxPMSkinDecl` so `SHADERPARM_DIVERSITY` is untouched on non-pmskin entities, and skips the fallback `player_brightskin` overlay in `q4m_cmdlist.cpp` for `models/pmskins/*` surfaces so Q4Max's own `_mask`/`_glow_pm` stages render 1:1.
   - Refines fallback `player_brightskin_fs` (`q4m_playervis.metal`) to union diffuse suit coverage with `*_bright_glow` and apply 3D hemisphere + view shading while keeping dark seams/straps/face/weapons uncolored.
   - Marks `[[position, invariant]]` on all 3D vertex shader outputs across `q4mtl/shaders/*.metal` (all 9 3D vertex shaders; `q4m_softparticle.metal` is fragment-only and pairs with `stage_vs` in `q4m_gui.metal`), compiles shaders with `-fpreserve-invariance` in `q4mtl/shaders/meson.build` (enforced by `scripts/check-q4m-shaders.zsh`), switches brightskin, rimlight, and outline mask draws from `Q4M_CMP_EQUAL` to `Q4M_CMP_LESS_EQUAL` with `Q4M_EmitViewScissor`, excludes `models/weapons/` from rimlight (verified in Scene 10 `q4m_scene10_rimlight.png`, weapon region `mae=0.0000`), and retains brightskin during local deathcam while still clearing outline and rimlight.

### 5-round alternating 4K A/B benchmark (Apple M5 Max, `3840x2160`)

Reproduced with `python3 tools/q4m_bench_4k.py --base-bin /tmp/q4m-mac-work/ab212-base --new-bin /tmp/q4m-mac-work/build/darwin-arm64 --retail-dir /tmp/q4m-mac-work/q4max-capture-data --rounds 5` on an idle Apple M5 Max comparing matched `-O3` release builds of baseline (`2c753c5`) vs candidate (`7c760cf`, post-review with `-fpreserve-invariance` and all fixes) across **5 alternating rounds** (`base, new` on rounds 1, 3, 5; `new, base` on rounds 2, 4) with `Q4M_OFFSCREEN=3840x2160`, `SDL_VIDEODRIVER=dummy`, `r_swapInterval 0`, `com_maxfps 0` (uncapped to avoid DVFS downclocking at a frame cap), `r_shadows 0`, `r_postAA 0`, `r_multiSamples 0`, `ui_retained 1`, `ui_retainedOpaqueBacking 0`, `Q4M_STATS=60`. Live `mp/q4dm1` workloads (`S2`, `S3`) lock the camera to an in-bounds elevated spawn (`setviewpos -4216 5184 528 0`) with `+set net_allowCheats 1 +set developer 1` and fail on any out-of-bounds or RetainedUI layer-allocation warning. All runs reported `pso_after_frame1=0`, `prog_skip=0`, `ring_ovf=0`, `0` `dynamic ring overflow` warnings (also verified under `Q4M_DEBUG_LOG=1`), and `0` layer-allocation warnings.

| Workload (4K `3840x2160`, uncapped, 5 alternating rounds) | Metric | Baseline (`2c753c5`) median [min..max] | New (`7c760cf`) median [min..max] | Delta |
|---|---|---:|---:|---:|
| **S1: Active multi-layer RetainedUI** (`title.rui`, `draws/f = 70.0` vs `70.0`) | FPS | 1,113.7 [1,103.5..1,133.3] | 1,479.2 [1,387.5..1,486.2] | **+32.8%** |
| | GPU avg | 0.88 [0.86..0.88] ms | 0.48 [0.46..0.51] ms | **-45.5%** |
| | GPU p99 | 1.12 [1.09..1.15] ms | 0.65 [0.48..0.70] ms | **-42.0%** |
| | Flip p50 / p99 | 2.30 / 2.56 ms | 0.59 / 0.73 ms | **-74.3% / -71.5%** |
| | Render passes (`segs/frame`) | 59.0 [59.0..59.0] | 30.0 [30.0..30.0] | **-49.2%** |
| | Startup warm-up (frames 1..60) `segs` / `gpu_avg` | 2,333 [1,844..2,521] / 1.28 [1.17..1.33] ms | 1,329 [956..1,599] / 0.91 [0.85..0.91] ms | **-43.0% / -28.9%** |
| | GPU `alloc` | 1,255.0 MB | 1,400.0 MB (+144 MB from 64 MiB x 3 ring) | +11.6% |
| **S2: Live `mp/q4dm1` + cycling HUD/weapon wheel** (`draws/f = 1,013.0` vs `1,015.0`) | Render passes (`segs/frame`) | 9.3 [9.3..9.3] | 7.8 [7.8..7.8] | **-16.1%** |
| | Startup warm-up `segs` / `gpu_avg` | 1,801 [1,734..1,986] / 1.41 [1.39..1.43] ms | 1,139 [1,002..1,245] / 0.97 [0.95..0.97] ms | **-36.8% / -31.2%** |
| | GPU avg / p99 | 1.78 [1.75..1.79] / 2.15 [2.04..2.24] ms | 1.87 [1.73..1.88] / 2.13 [2.04..2.14] ms | +5.1% / **-0.9%** |
| | FPS / Flip p50 | 467.6 [462.2..476.4] / 2.02 ms | 451.2 [445.0..456.6] / 2.17 ms | -3.5% / +7.4% |
| | GPU `alloc` | 1,428.1 [1,427.8..1,431.2] MB | 1,428.4 [1,427.7..1,431.5] MB | +0.0% (bounded layers offset +96 MiB ring) |
| **S3a: Live `mp/q4dm1` combat (`g_doubleVision 1`)** (`dmg_shellshock` + `damage_lightninggun` + `testClassicLight` + `_attack`, `draws/f = 992.9` vs `992.8`) | GPU avg / p99 | 1.14 [1.12..1.25] / 1.23 [1.23..1.35] ms | 1.11 [1.10..1.66] / 1.25 [1.21..1.82] ms | **-2.6%** / +1.6% |
| | Flip p50 / p99 | 1.43 / 1.60 ms | 1.41 / 1.57 ms | **-1.4% / -1.9%** |
| | `copy_c` (measurement sum) / `segs/frame` | 1,457 [1,427..1,497] / 3.0 | 1,387 [1,281..1,457] / 3.0 | parity (`1.0 copy_c/f`) |
| | Startup warm-up `segs` / `gpu_avg` | 1,771 [1,769..1,923] / 1.41 [1.41..1.41] ms | 1,107 [972..1,202] / 0.95 [0.94..0.97] ms | **-37.5% / -32.6%** |
| **S3b: Live `mp/q4dm1` combat (`g_doubleVision 0` default)** (`draws/f = 992.5`, vs baseline `S3a`) | `copy_c` (measurement sum) / `segs/frame` | 1,457 [1,427..1,497] / 3.0 | **0 [0..0]** / **2.0** | **-100% / -33.3%** |
| | FPS | 748.2 [740.0..757.5] | 780.1 [653.2..787.4] | **+4.3%** |
| | GPU avg / p99 | 1.14 [1.12..1.25] / 1.23 [1.23..1.35] ms | 0.95 [0.89..1.55] / 1.04 [0.96..1.76] ms | **-16.7% / -15.4%** |
| | Flip p50 / p99 | 1.43 / 1.60 ms | 1.27 / 1.40 ms | **-11.2% / -12.5%** |

Benchmark notes: `S1` confirms exact draw parity (`70.0` draws/frame across all 10 runs) while cutting `segs/frame` from `59.0` to `30.0` (eliminating all 29 default-FB load/store ping-pongs), cutting `gpu_avg` by `45.5%` (`0.88 -> 0.48 ms`), and cutting `flip_p50` by `74.3%` (`2.30 -> 0.59 ms`). `S2` verifies live 4K `mp/q4dm1` with `remastered_marine.rui` + actively cycling `weapon_wheel_marine.rui` slots 1–9 (`~1,014` draws/frame): `segs/frame` drops `9.3 -> 7.8` (`-16.1%`), startup warm-up drops `1,801 -> 1,139` segs (`-36.8%`) and `1.41 -> 0.97 ms` GPU (`-31.2%`), `gpu_p99` tightens (`2.15 -> 2.13 ms`), and bounded layers reclaim `~99 MB` of RetainedUI VRAM so total `alloc` matches baseline (`1,428.4` vs `1,428.1 MB`) despite the `+96 MiB` larger 4K dynamic ring; the `-3.5%` CPU-bound FPS delta (`467.6 -> 451.2`, `+0.08 ms/f` CPU vertex remapping during slot switches) is `<2%` of a 250 fps (`4.0 ms`) budget and lets Apple Silicon DVFS sit slightly lower on `gpu_avg` (`1.78 -> 1.87 ms`, overlapping `[1.73..1.88]`). `S3a` confirms `-fpreserve-invariance` and the scheduler add zero GPU cost on live 3D combat (`1.14 -> 1.11 ms`, Round 5 had one background OS spike to `1.66 ms` / `1.55 ms` in `[min..max]`), and `S3b` confirms the new `Q4Max 240 (Bots OK)` default `g_doubleVision 0` eliminates every full-4K `copy_c` (`1,457 -> 0`), cuts `segs/frame` `3.0 -> 2.0`, and lowers combat `gpu_avg` by `16.7%` (`1.14 -> 0.95 ms`) and `gpu_p99` by `15.4%` (`1.23 -> 1.04 ms`). Off-screen `fs_game q4max` live smoke on retail `mp/q4dm1` passed (`686` frames, `0` errors, `pso_after_frame1=0`, `prog_skip=0`, `ring_ovf=0`). Live on-screen verification of plasma/LG combat feel and Q4Max `pmskins` visual fidelity on the restaged signed `/tmp/q4m-mac-work/Quake 4 Native.app` requires an interactive display run.

## MetalFX spatial upscaling (#229)

The Display settings keep Volumetric Lighting, Volumetric Detail, Screen-Space Reflections and Screen-Space Bounce Light. Patch 0017 removes the Vulkan-only Ray Tracing controls from the retained and classic menus. The build regenerates the desktop and touch screens for both campaigns and packs them into the local archives.

With Dynamic Resolution on, the renderer samples completed Metal frame command buffers. The completion handler publishes the duration, frame number and timing generation under the stats lock. The next frame hands the latest sample to RendererMetrics, which rejects samples from earlier generations. Readbacks and the separate presenter skip this feedback path. The default budget is the rounded interval at `com_maxfps` (4,167 µs at 240, 8,000 µs at 125). An uncapped game uses the display refresh. A positive `r_dynamicResolutionTargetMsec` overrides both. `r_dynamicResolutionTargetUtilization` defaults to 100%.

To check the controller, enable `r_rendererDynamicResolution 1`, set `r_dynamicResolutionMinScale 50` and inspect `rendererTemporalPresentationStatus` after several frames. Expect `dynamicActive=1`, `timingValid=1` and a nonzero GPU time. A fast GPU can stay native. To exercise the floor, temporarily set `r_dynamicResolutionTargetMsec 0.1`, then restore 0. With dynamic resolution off, `r_screenFraction 75` forces 75% on both axes. Restore 100 for native. The Linux null backend reports timing unavailable.

Multiplayer keeps its direct path at native size. Reduced views use the game's color and depth targets, including the portal sky and scene effects. The viewport follows the target so the full camera view fits. Metal resolves MSAA before sampling and preserves intermediate copies needed by heat haze and soft particles. MetalFX writes into the native frame texture before HUD, weapon wheel, menus and console. The scaler is reused at matching dimensions and formats. Unsupported devices and ratios beyond 2× retain the fullscreen scale shader. In `q4m: stats`, `scale` is the latest scene percentage and `mfx` counts MetalFX encodes in that window.

### Off-screen verification

On Linux the SYSTEM runtime ran 532,124 checks across twelve locales and the host tests checked the experimental settings and all four remaining lighting entries. All four generated system documents were also checked for leftover controls, status keys, scope text and Ray Tracing localization IDs. The null renderer reported `dynamicActive=0` and budgets of 4,167, 8,000 and 2,500 µs at 240 fps, 125 fps and an explicit 2.5 ms respectively.

On the M5 Max, run `scripts/q4-metal.zsh fixture` then `smoke` and `shot` with `MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1`. The two MetalFX captures compare the full frame against the native soft-particle and heat-haze scenes. Checking only for a nonblank image missed an early bug where the full-sized viewport cropped the camera view.

### 4K combat benchmark

The test uses the `S3_q4dm1_combat_dv0` workload from `tools/q4m_bench_4k.py` with shadows enabled and 4× MSAA. The camera, damage, firing and light commands are the same in every run. Post AA is off, soft particles and RetainedUI are on, and the 3840×2160 off-screen client uses the dummy SDL driver, no vsync and no frame cap. The dynamic case deliberately forces GPU pressure with a 0.5 ms target and 50% floor. That budget exercises the controller even on this fast GPU.

For each round, run the base build at 100%, then the candidate at 100%, 50%, 75% and dynamic. Reverse that order in even rounds. Wait an extra 500 ms after equipping the player, then sample only the 60-frame windows between the two measurement markers. GPU time is the median of those windows' mean command-buffer durations. FPS includes CPU work and submission. Startup, map loading and display scanout are outside the measurement. Both builds use the release flags. Validation and profiling run separately.

**MetalFX reduced GPU time against the base build in every round.** Against the candidate at native resolution, 50% and dynamic won all five rounds and 75% won four. At native resolution the difference was smaller than run-to-run variation. The base was `aa7d5a2` and the candidate was `f5a8355` on an M5 Max (18 CPUs, one-minute load 2.33 before and 1.95 after). The five individual GPU times below are in milliseconds. Brackets give the minimum and maximum across runs.

| Mode | GPU ms by round | Median GPU ms [range] | Median off-screen fps [range] |
| --- | --- | --- | --- |
| Base 100% | 2.630, 2.585, 2.620, 2.710, 2.630 | 2.630 [2.585–2.710] | 410.7 [397.3–416.1] |
| Native 100% | 2.600, 2.650, 2.675, 2.780, 2.570 | 2.650 [2.570–2.780] | 412.9 [388.3–418.1] |
| Manual 50% | 1.140, 1.275, 1.350, 1.410, 1.260 | 1.275 [1.140–1.410] | 615.1 [586.3–643.3] |
| Manual 75% | 2.020, 2.180, 2.210, 2.230, 2.590 | 2.210 [2.020–2.590] | 520.6 [450.3–569.6] |
| Dynamic at 50% | 1.260, 1.140, 1.370, 1.320, 1.595 | 1.320 [1.140–1.595] | 615.6 [568.0–634.0] |

Every reduced window recorded 60 MetalFX encodes for 60 frames. Native recorded zero. All 25 runs reached the end marker with `pso_after_frame1=0`, no skipped programs and no ring overflows. Dynamic reported valid GPU timing and settled at 50%. The default 240 fps budget is much looser and can leave this scene at native resolution.

The native scene is sensitive to pixel cost. At 50% the world covers a quarter of the pixels, but all modes still issue roughly 1,040 draws per frame. The CPU submits the same geometry, and MetalFX and the HUD still write 4K. In a separate native run the client sampled at 79% of one CPU core, with the Python driver below 1%. A 52% reduction in GPU time at 50% yielded 49% higher off-screen throughput. These runs exclude display pacing and cannot establish a frame-rate guarantee on screen.

### Validation results

Both platforms generated `pak0.pk4` with MD5 `712344034964a822368ac0ecfac9f56b`, matching the generated header. On macOS, Metal API and shader validation passed smoke, shot, 20 video restarts and four game module reloads. Full-frame correlation to native was 0.9911 for the 50% soft-particle scene and 0.9721 for the 75% 4× MSAA heat-haze scene. The retail map with the weapon wheel exercised 50%, 60%, 70%, 75% and 85% both manually and as dynamic floors under a 0.1 ms target, first with post AA and MSAA off and then with post AA on and 4× MSAA. The 240 and 125 fps targets reported 4,167 and 8,000 µs with vsync enabled. Fullscreen transitions and visual inspection on the physical display remain untested.

### Hyperblaster combat and local presentation (#230)

Patch 0018 adds **Camera bob and tilt** in Settings → Game → Motion and **Hide player corpses** in MP Preferences → Combat. Both use local archived booleans, initially off. The steady eye uses the smoothed origin, gravity and nodal offset. It samples neither damage nor firing kick. Enable bob to see the effect of the firing kick slider. Fresh settings have `g_viewKick 0` and `cl_gunBob 1`. Selecting **Q4Max 240 (Bots OK)** explicitly switches off camera bob, classic dynamic lights and double vision. Joining a server leaves the saved choices alone.

With bodies visible the bright color follows the usual team and viewer rules until the death material takes over. The separate color pass cannot clip to burn coverage, so it stops at the start of dissolve. Hiding uses render submissions only. The original model, view restrictions and shadow flags remain on the game entity. Freeze Tag objectives stay visible.

Set `Q4M_PROFILE=1` for a separate diagnostic run. Capture stderr. Group `q4mp` records by frame and use each `window` record's last frame and count to match the stats interval. The UI frame's upper 32 bits count video restarts. Game simulation and prediction may run several times per draw. Draw includes UI work, and CPU spans can overlap the GPU. Times are milliseconds. Segment records give the split reason, target and dimensions before scheduling. Blocked counts producers encountering a dependency. Slot changes, cache misses and document timings identify costly compositions. Light IDs are local to the view. Source 0 covers other lights, 1 authored projectiles, 2 classic projectiles, 3 classic impacts and 4 classic muzzle flashes. With `Q4M_FLIP_TRACE` the final field on S, N and F is the frame number. Off-screen F is completion only.

#### Five alternating rounds at 3840×2160

The claim tested was that coalescing classic lights reduces draws and time per frame during sustained fire. The comparison used the M5 Max (18 CPUs, initial load 1.49, no game running), release builds of 1db318d and 3b2d397, the same retail data, dummy SDL and off-screen Metal at 1×. Run under the Mac build lock with independent baseline and candidate build directories.

```sh
python3 tools/q4m_bench_4k.py --plasma --base-bin /tmp/base230 \
  --new-bin /tmp/q4m-mac-work/build/darwin-arm64 \
  --retail-dir /tmp/q4m-mac-work/q4max-capture-data --work-dir /tmp/run230
```

The test holds fire with `in_presentationViewProbeAttack` in slot 3 on mp/q4dm1. The movement probe rejects `_attack`. Damage and hit markers repeat every 200 ms. Each round runs the baseline, budgeted and competitive configurations, reversing the order on even rounds. The competitive column isolates the classic lights setting with double vision already off everywhere. Shadows, post AA, vsync and frame cap are off. Each run takes the median of 19–23 complete 60-frame windows after discarding the first partial overlap with warm-up. Production time is 1000 divided by median FPS. GPU p99 is the median of window percentiles. Values below are medians and ranges over five runs.

| Configuration | Draws/frame | Production ms | GPU p99 ms |
| --- | ---: | ---: | ---: |
| Baseline | 1074.4 (1066.6–1076.1) | 1.607 (1.473–1.645) | 1.395 (1.290–1.410) |
| Budgeted | 1055.5 (1046.7–1063.7) | 1.572 (1.449–1.614) | 1.310 (1.280–1.370) |
| Competitive | 1022.3 (1017.6–1030.6) | 1.491 (1.356–1.501) | 1.260 (1.090–1.295) |

Draw counts fell in every round. **Timing is inconclusive** given overlapping ranges. All 15 runs saw live Hyperblaster projectiles, zero late pipelines, program skips or ring overflows. Median encoder count stayed at 2.13 per frame. This single-player firing lane on a local MP server was already inside 4.17 ms and did not reproduce the reported 2,045 draws per frame. The off-screen workload cannot establish display cadence.

#### Overlapping light stress case

Repeat the command with `--plasma-burst` in place of `--plasma` and a fresh work directory. This is a synthetic crowd of shots in the same scene. Instead of the repeated hits and damage, the server launches three extra Hyperblaster projectiles at the same target every 80 ms, 25 times during held fire. All 15 runs logged 75 successful launches each inside the measurement, with no warnings or errors there. Same baseline and order, candidate ac22ab0, 17–23 windows per run.

| Configuration | Draws/frame | Production ms | GPU p99 ms |
| --- | ---: | ---: | ---: |
| Baseline | 1367.6 (1364.6–1371.3) | 1.784 (1.708–1.852) | 1.890 (1.810–3.440) |
| Budgeted | 1252.3 (1248.8–1257.9) | 1.633 (1.531–1.674) | 1.575 (1.420–3.080) |
| Competitive | 1214.7 (1211.8–1217.6) | 1.516 (1.433–1.552) | 1.460 (1.400–1.525) |

Production was faster in this stress case. All five budgeted times beat all five baseline times (two-sided exact rank sum p=0.0079). Removing 8.4% of draws coincided with an 8.4% reduction in production time. GPU p99 improved in each paired round but the lights-on ranges overlap, including a slow fifth round on both sides. Competitive GPU p99 stayed below the baseline range.

A separate `Q4M_PROFILE=1` run on ac22ab0 sampled the last 1.8 seconds of ordinary fire, excluding the last 50 ms. Classic muzzle and flying bolt lights added 18.2 and 14.8 interaction draws per frame respectively, above 643.8 other interactions. Neither produced a draw with classic lights off. Impact lights contributed no visible interactions at this angle. With lights on, game draw took 0.750 ms including 0.156 ms of UI, command building 0.197 ms, encoding 0.437 ms and commit 0.004 ms. Frame semaphore waits rounded to zero. A separate `testDeath` run showed frame semaphore waits of 0.246 ms and UI of 0.045 ms, including 0.002 ms for view_effects.rui. The simplified vignette used one cached composition on settled frames where the full effect used three. These are diagnostic samples. Neither a five-encoder production stall nor a general bottleneck in the MP feed was established.

### Dynamic resolution and frame pacing (#256)

Patch 0023 counts **four consecutive over-budget samples** before lowering the scene scale. A 15 ms spike counts once, just like a 5 ms sample at 240 fps. Each decision moves five percentage points within the configured bounds. Recovery takes at least 60 samples below 80% of budget. Duplicate samples and queued frames from the previous scale cannot trigger another step. A timing-generation or configuration change clears the streaks. The old drop and raise step CVars no longer control the step size. With dynamic resolution enabled, a manual fraction below 100 caps the automatic range. With it disabled the manual fraction still sets the exact scale.

The Metal backend keeps up to 12 spatial scalers keyed by input and output dimensions and formats. It detaches the input and output immediately after each encode. Scene images use exact-size textures so viewports, MSAA resolves, scene copies and fullscreen shader fallback all see the same dimensions. The backend allocates backing storage on first use, which lets the fast path skip unused post-process targets. The pool holds up to 144 detached textures, enough for twelve scene and copy attachments at twelve sizes. Each key includes the image name, dimensions, format and sample count. Resizing the output invalidates the pool and prevents old live images from returning to it. Shutdown releases both caches.

In each stats window, `mfx_new` counts newly created spatial scalers and `rt_new` counts new render-target textures from the image allocator, including unrelated targets. First use of a scale can still allocate. The pool trades a higher memory plateau for reuse on subsequent visits.

**Validated scale sweep.** On an M5 Max, `verify --scope renderer` with `MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1` passed smoke, 5,048 pipeline checks and 40 shots. Linux null passed the same scope and the patched native `TemporalPresentationCoreTest` passed separately. The live off-screen sweep used 3840×2160 `mp/q4dm1`, shadows, 4× MSAA, a 50% minimum and `r_dynamicResolutionTargetMsec 1000` so validation overhead could never drive the controller below the requested ceiling. After enabling dynamic resolution, wait 150 frames, set `r_dynamicResolutionMaxScale` from 95 to 50 in steps of five for eight frames each, then restore 100 for 100 frames. This warmed ten scalers and 50 attachments. Hold each of **100 → 85 → 75 → 60 → 50 → 75 → 100** for 85 frames. All 425 reduced frames used MetalFX, with zero scaler or target creations, no late PSOs and no validation errors. The device reported 4,285.95–4,286.58 MiB allocated.

**Timing method.** Use separate release builds of `af633f8` and `a2fc334`, including each build's own renderer dylib. Use `run_one` in `tools/q4m_bench_4k.py` with the S3 combat DV0 config, shadows on, and `in_presentationViewProbeAttack 1` and `0` in place of the two movement probes. Keep the 4K dummy SDL driver, no cap or vsync, 60-frame stats, no validation or profiling. After `give all`, enable dynamic resolution with minimum 50, target 4.167 ms and debug 1, then wait 150 frames. Run two workloads.

- **Light** uses 2× MSAA and holds the 240 Hz budget through the two seconds of combat.
- **Pressure** uses 4× MSAA and the ceiling warmup above. Before the eight 250 ms waits, set the target to 0.5, 0.5, 4.167, 4.167 ms, then repeat. Each change resets the ceiling, so this measures repeated descents under forced pressure. The controller test separately checks gradual recovery.

Alternate A/B and B/A for five rounds per workload. Read `rendererTemporalPresentationStatus` before the end marker. Exclude the first stats window crossing the start marker and any partial windows. Each run contributes the median of its remaining window values. Off-screen flip time runs from submission to command-buffer completion. It includes queueing and excludes scanout.

**Results.** Under pressure the worst 60-frame window's flip p99 fell in all five pairs. The median of those worst windows fell from 11.18 to 8.81 ms. Typical flip latency did **not** show a consistent improvement. The pressure p50 was higher in four rounds, and throughput ranges overlap. The new controller renders more native frames. In light combat the old controller dropped 3 and 14 times in rounds 4 and 5, while the candidate held 100% in every round. The M5 Max had 18 CPUs, no competing game, and one-minute load of 2.19 before and 2.72 after. Brackets give the range across runs.

| Workload and build | FPS | GPU mean (ms) | Flip p50 (ms) | Flip p99 (ms) | Worst window p99 (ms) |
|---|---|---|---|---|---|
| Light A | 530 [497–540] | 1.92 [1.89–2.02] | 3.40 [2.71–4.34] | 4.39 [4.11–6.01] | 6.70 [6.57–8.42] |
| Light B | 508 [415–534] | 1.92 [1.91–2.55] | 2.59 [2.38–6.25] | 4.01 [3.13–6.96] | 6.71 [6.18–9.21] |
| Pressure A | 446 [431–474] | 1.94 [1.84–1.96] | 1.78 [1.56–2.47] | 7.01 [5.77–7.42] | 11.18 [11.01–12.68] |
| Pressure B | 442 [420–457] | 2.11 [1.75–2.33] | 3.75 [1.86–6.30] | 7.16 [6.96–7.32] | 8.81 [8.51–9.27] |

| Round | Light A / B drops | Pressure A / B drops | Pressure A / B worst window p99 (ms) | Pressure A / B allocation (MiB) |
|---|---|---|---|---|
| 1 | 0 / 0 | 28 / 20 | 11.18 / 8.51 | 1836–2581 / 4232–4233 |
| 2 | 0 / 0 | 30 / 20 | 11.16 / 8.80 | 1835–2563 / 4235–4237 |
| 3 | 0 / 0 | 30 / 20 | 12.68 / 9.27 | 1842–2257 / 4233–4234 |
| 4 | 3 / 0 | 32 / 20 | 11.01 / 8.81 | 1835–2077 / 4237–4238 |
| 5 | 14 / 0 | 36 / 20 | 11.55 / 8.93 | 1840–2406 / 4231–4232 |

All 20 runs exited successfully with valid dynamic GPU feedback and about 1,100–1,120 draws per frame. No late PSOs, skipped programs, ring overflows or failed allocations occurred. The baseline logged first-use post-process material warnings in the two light runs that dropped. Every B pressure run descended 95 through 50 twice, with 424–458 measured MetalFX encodes and `mfx_new=0`. Total allocation varied by at most 1.53 MiB within each warmed B pressure run. Combat still logged 14–15 new image targets per run even at constant native size. The isolated sweep above separates scale changes from those allocations. At 4× MSAA the pool retains roughly 2.5 GiB beyond the initial native footprint. Changing MSAA now flushes that pool.

A separate `Q4M_PROFILE=1` pressure run recorded median build, encode and commit times of 0.243, 0.629 and 0.003 ms across 666 intact profile records. The GPU and its queue dominate at native resolution. At 442 fps the frame interval is 2.26 ms, close to the 2.11 ms GPU work. Pooling removes repeat allocations but leaves that pixel cost intact. This benchmark cannot establish on-screen 240 Hz pacing.

## CI and real-Mac Metal 3 verification

`.github/workflows/q4-metal.yml` runs four required jobs while preserving the fast `launcher-bundle` path on launcher-only pull requests:

- `q4mtl Linux (null backend + audits)`: build, audit, smoke, and every OS-independent suite (patches, shaders, config, gltypes, protocol unit tests, full bundle sandbox).
- `q4mtl Linux (protocol 285 e2e)` and `q4mtl Linux (protocol 285 auto-download e2e)`: complementary halves of `client-e2e` (`--skip 12` and `--only 12`). Clients run concurrently, one per CPU; scenarios that measure tick rates hold two CPUs per client. Pass `--jobs 1` to run them one at a time.
- `q4mtl macOS arm64 (Metal 3 + bundle + FirstStart)`: launcher, Metal 3 build, audit, shadercheck, smoke, shot, `test-q4-native-bundle.zsh --platform` (compiled `launch` stand-in and collect-logs on macOS tools), `bundle`, and `release_check`.

- **Caching (`actions/cache/restore@v4`, saved on `main` only):** caches the pinned `openQ4` mirror (`~/.cache/q4-metal/openq4.git`), tarballs and Meson subproject wraps (`~/.cache/q4-metal/tarballs`), built SDL3/OpenAL Soft installs (`~/.cache/q4-metal/deps`), pure-compat paks (`~/.cache/q4-metal/pure-compat`), `ccache` (`~/.cache/q4-metal/ccache`), and `Sparkle` (`games/shared/.cache`). Keys hash runner OS/arch, compiler/CMake/Ninja/Meson/ccache/Xcode/SDK versions, environment flags, pins/scripts/patches/workflow/`meson.build` trees, and (for `ccache`) the `games/quake4/q4mtl` tree.
- **Linux GCC 15 OpenAL Soft build:** OpenAL Soft 1.25.2 disables CMake C++20 module scanning (`CMAKE_CXX_SCAN_FOR_MODULES=OFF`, `CMAKE_CXX_MODULE_STD=OFF`, `ALSOFT_ENABLE_MODULES=OFF`) and relaxes `-Werror=undef` strictly inside the unpacked OpenAL Soft tarball so GCC 15 builds cleanly without weakening any `q4mtl` compiler warnings.
- **Hosted macOS paravirtual GPU detection (fail closed):** `scripts/q4-metal.zsh metal-probe` checks `kern.hv_vmm_present`, `MTLCreateSystemDefaultDevice()`, `MTLGPUFamilyApple7`, `MTLGPUFamilyMetal3`, and `supportsBCTextureCompression`. Only when running under GitHub Actions (`GITHUB_ACTIONS=true`) inside a VM (`hv_vmm=1`) whose paravirtual GPU lacks Metal 3 / Apple7 does CI substitute a separate `work/q4m/build/darwin-arm64-null` null-backend build for `smoke` and `shot`, while still building, auditing, shader-checking (`q4mshadercheck`), bundling, and running `release_check` against the real Metal 3 `work/q4m/build/darwin-arm64` binaries. On bare-metal Apple Silicon (`hv_vmm=0`), live Metal 3 `smoke` and `shot` are always mandatory and fail closed.
- **Opt-in real-Mac Metal 3 gate (`verify-mac`):** run `zsh games/quake4/scripts/q4-metal.zsh verify-mac` on bare-metal Apple Silicon after major renderer or engine changes. It verifies bare-metal Apple Silicon Metal 3 hardware, refuses to run if a game, launcher, Wine/CrossOver, or Media Creation capture (`ffmpeg`, `screencapture`, `OBS`, `media/scripts/`, or capture lock `${XDG_CACHE_HOME:-$HOME/.cache}/onmac-media/capture.lock`) is active, and runs `fetch`, patch/shader/config audits, `deps`, `build`, `audit`, `shadercheck`, `fixture`, live Metal 3 `smoke`, live Metal 3 `shot`, protocol unit tests, bundle sandbox tests, `Q4M_BUNDLE=app` `bundle`, and `release_check`. Optional flags: `--skip-build`, `--with-soak`, `--with-launcher`, `--dry-run` (override busy guard only explicitly via `Q4M_VERIFY_MAC_ALLOW_BUSY=1`).
