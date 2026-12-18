#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
SHARED="${ROOT:h}/shared"
source "$SHARED/scripts/common.zsh"

OPENQ4_COMMIT="846507f844ec6df2b13b8b62cc8a5c8091fc2e57"
Q4M_WORK="${Q4M_WORK:-$WORK/q4m}"
Q4M_SRC="${Q4M_SRC:-$Q4M_WORK/src}"
Q4M_PATCH_DIR="$ROOT/patches/openq4"

say() { print -r -- "[check-q4m-patches] $*"; }
die() { print -r -- "[check-q4m-patches] $*" >&2; exit 1; }

[[ -d "$Q4M_SRC/.git" ]] || die "missing $Q4M_SRC: run scripts/q4-metal.zsh fetch first"

head_sha="$(GIT_NO_LAZY_FETCH=1 git -C "$Q4M_SRC" rev-parse HEAD)"
[[ "$head_sha" == "$OPENQ4_COMMIT" ]] || die "HEAD mismatch in $Q4M_SRC: got $head_sha, expected $OPENQ4_COMMIT"

python3 - "$Q4M_SRC" "$Q4M_PATCH_DIR" "$ROOT/scripts/q4-metal.zsh" "$OPENQ4_COMMIT" <<'PY'
import os
import pathlib
import re
import subprocess
import sys
import tempfile

src = pathlib.Path(sys.argv[1])
patch_dir = pathlib.Path(sys.argv[2])
q4_script = pathlib.Path(sys.argv[3])
pin = sys.argv[4]

# Declared per-patch file allowlists (exact set of files each patch may touch).
DECLARED_PATCHES = {
    "0051-mvd-seek-weapon.patch": {
        "src/framework/async/MultiViewDemo.cpp",
        "src/game/Game_network.cpp",
        "src/game/Player.cpp",
        "src/game/Player.h",
    },
    "0050-steady-view-weapon.patch": {
        "src/game/Player.cpp",
        "src/game/Player.h",
        "src/game/Weapon.cpp",
    },
    "0049-q4ntum-occupancy-chain-planner.patch": {
        "src/game/bots/Duel.h",
        "src/game/bots/DuelChainPlanner.h",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelOccupancy.h",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/DuelTactics.inc",
        "src/game/bots/DuelZoneGraph.h",
        "src/game/bots/DuelZoneGraph.inc",
        "src/game/bots/LivePolicy.inc",
    },
    "0048-pure-lang-fallback-and-dlcache.patch": {
        "src/framework/Common.cpp",
        "src/framework/FileSystem.cpp",
        "src/framework/FileSystem.h",
        "src/framework/async/AsyncClient.cpp",
    },
    "0047-openq4-master-proto242.patch": {
        "src/framework/DeclManager.cpp",
        "src/framework/FileSystem.cpp",
        "src/framework/FileSystem.h",
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncClient.h",
        "src/framework/async/AsyncNetwork.cpp",
        "src/framework/async/AsyncNetwork.h",
        "src/framework/async/NetworkSystem.cpp",
        "src/framework/async/NetworkSystem.h",
        "src/framework/async/ServerScan.cpp",
        "src/framework/async/ServerScan.h",
        "src/framework/declManager.h",
        "src/game/Game_local.h",
        "src/game/Game_network.cpp",
        "src/game/MultiplayerGame.cpp",
        "src/game/mp/IdentityHost.cpp",
    },
    "0046-q4ntum-nav-zone-matrix.patch": {
        "src/game/bots/NavMesh.cpp",
        "src/game/bots/DuelZoneGraph.h",
        "src/game/bots/DuelZoneGraph.inc",
    },
    "0045-q4ntum-duel-sanity.patch": {
        "src/game/bots/Bot.cpp",
        "src/game/bots/Duel.h",
        "src/game/bots/DuelCombat.inc",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/LivePolicy.inc",
    },
    "0044-q4ntum-pro-duel-fixes.patch": {
        "src/game/Player.cpp",
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/Duel.h",
        "src/game/bots/DuelCombat.inc",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/DuelTactics.inc",
        "src/game/bots/LivePolicy.inc",
    },
    "0043-q4ntum-duel-trace.patch": {
        "src/framework/async/MultiViewDemo.cpp",
        "src/game/DemoTelemetry.inc",
        "src/game/Game_network.cpp",
        "src/game/bots/Bot.cpp",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelTrace.inc",
        "src/game/bots/LivePolicy.inc",
    },
    "0042-q4ntum-spawn-control.patch": {
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/Duel.h",
        "src/game/bots/DuelCombat.inc",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/DuelTactics.inc",
        "src/game/bots/LivePolicy.inc",
    },
    "0041-q4ntum-duel-iq.patch": {
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelCombat.inc",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/DuelTactics.inc",
        "src/game/bots/LivePolicy.inc",
    },
    "0040-q4ntum-top16-cal.patch": {
        "src/game/bots/Bot.cpp",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelCombat.inc",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/LivePolicy.inc",
    },
    "0039-q4ntum-polish.patch": {
        "src/game/bots/Bot.cpp",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelCombat.inc",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/DuelTactics.inc",
        "src/game/bots/LivePolicy.inc",
        "src/game/bots/NavMesh.cpp",
    },
    "0038-q4ntum-clean-refactor.patch": {
        "content/baseoq4/pak0/botfiles/characters/q4ntum.bot",
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelCombat.inc",
        "src/game/bots/DuelMovement.inc",
        "src/game/bots/DuelPerception.inc",
        "src/game/bots/DuelRanker.h",
        "src/game/bots/DuelRankerWeights.inc",
        "src/game/bots/DuelTactics.inc",
        "src/game/bots/LivePolicy.inc",
        "src/game/bots/NavMesh.cpp",
        "src/game/bots/NavMesh.h",
        "src/game/bots/Q4Policy.h",
    },
    "0037-q4ntum-v5c-rl.patch": {
        "src/game/bots/Q4Policy.h",
        "src/game/bots/Bot.cpp",
        "src/game/bots/LivePolicy.inc",
    },
    "0036-q4ntum-v5-brain.patch": {
        "tools/ui/remastered_hud_scoreboard.py",
        "content/baseoq4/pak0/botfiles/characters/kestrel.bot",
        "content/baseoq4/pak0/botfiles/characters/q4ntum.bot",
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/game/Entity.cpp",
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/BotCharacter.cpp",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/LivePolicy.inc",
        "src/game/bots/Q4Policy.h",
        "src/game/bots/brain_v1.cpp",
        "src/game/bots/brain_v1.h",
        "src/game/mp/HitFeedback.cpp",
    },
    "0034-ndmo85-projectiles-sync.patch": {
        "src/framework/async/MultiViewDemo.cpp",
        "src/framework/async/RetailNetDemo.cpp",
    },
    "0035-bot-demo-telemetry.patch": {
        "src/game/bots/Duel.inc",
        "src/game/mp/HitSounds.cpp",
        "src/framework/async/AsyncNetwork.cpp",
        "src/framework/async/MultiViewDemo.cpp",
        "src/game/DemoTelemetry.inc",
        "src/game/Entity.cpp",
        "src/game/Game_network.cpp",
        "src/game/Item.cpp",
    },
    "0033-ndmo85-playback-sync.patch": {
        "src/framework/VideoCapture.cpp",
        "src/framework/VideoCapture.h",
        "src/framework/async/MultiViewDemo.cpp",
        "src/framework/async/RetailNetDemo.cpp",
    },
    "0032-kestrel-v4-brain-weapons-movement.patch": {
        "content/baseoq4/pak0/botfiles/characters/kestrel.bot",
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/framework/Session.cpp",
        "src/framework/Session_menu.cpp",
        "src/framework/async/AsyncNetwork.cpp",
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelRanker.h",
        "src/game/bots/DuelRankerWeights.inc",
        "src/game/bots/NavMesh.cpp",
        "src/game/bots/NavMesh.h",
        "src/ui/UserInterfaceRetained.cpp",
        "tools/ui/retained_create_server.py",
        "tools/ui/retained_tooltips.py",
    },
    "0001-meson-renderer-mtl.patch": {
        "meson.build",
        "meson_options.txt",
        "tools/build/meson_sources.py",
    },
    "0002-loader-metal-api.patch": {
        "src/framework/Common.cpp",
        "src/renderer/RendererModule.cpp",
        "src/renderer/RendererModule.h",
        "src/sys/posix/posix_syscon.cpp",
        "src/ui/SettingsDisplayService.cpp",
    },
    "0003-window-metal-surface.patch": {
        "src/framework/Common.cpp",
        "src/renderer/RenderModuleAPI.h",
        "src/sys/sdl3/sdl3_backend.cpp",
    },
    "0004-nongl-module-hooks.patch": {
        "src/framework/Session_menu.cpp",
        "src/renderer/ImageManager.cpp",
        "src/renderer/Interaction.cpp",
        "src/renderer/Material.cpp",
        "src/renderer/ModelDecal.cpp",
        "src/renderer/Model_md5r.cpp",
        "src/renderer/ModernClusteredLighting.cpp",
        "src/renderer/ModernShadowPlanner.cpp",
        "src/renderer/RenderSystem.cpp",
        "src/renderer/RenderSystem.h",
        "src/renderer/RenderSystem_init.cpp",
        "src/renderer/RendererBackendHooks.h",
        "src/renderer/RendererConsumedPolicy.cpp",
        "src/renderer/RendererGLModule.cpp",
        "src/renderer/RendererMetrics.cpp",
        "src/renderer/RendererResourceSettings.cpp",
        "src/renderer/SavePreviewCapture.cpp",
        "src/renderer/SavePreviewCapture.h",
        "src/renderer/TemporalPresentation.cpp",
        "src/renderer/VertexCache.cpp",
        "src/renderer/tr_light.cpp",
        "src/renderer/tr_local.h",
        "src/renderer/tr_rendertools.cpp",
        "src/sys/linux/local.h",
    },
    "0005-qgl-types-only.patch": {
        "meson.build",
        "src/renderer/Image_load.cpp",
        "src/renderer/RenderSystem_init.cpp",
        "src/renderer/qgl.h",
        "src/sys/macos/macos_compat.mm",
        "src/sys/macos/macos_misc.mm",
    },
    "0006-policy-tests-fork.patch": {
        "tools/tests/fatal_error_startup_safety.py",
        "tools/tests/level_load_cache.py",
        "tools/tests/material_hit_map_lifetime.py",
        "tools/tests/openxr_vr_contract.py",
        "tools/tests/pure_image_cache_eviction_contract.py",
        "tools/tests/renderer_gpu_frame_timing.py",
        "tools/tests/renderer_mp_flat_items.py",
        "tools/tests/renderer_pbr_materials.py",
        "tools/tests/renderer_settings_reports.py",
        "tools/tests/renderer_temporal_presentation.py",
        "tools/tests/renderer_vid_restart_route.py",
        "tools/tests/renderer_vulkan_md5r_compatibility.py",
        "tools/tests/renderer_vulkan_shadow_compatibility.py",
        "tools/tests/renderer_vulkan_static_geometry.py",
        "tools/tests/sdl3_strict_window.py",
        "tools/tests/settings_menu_coverage.py",
        "tools/tests/ui_retained_atlas.py",
        "tools/tests/video_capture_contract.py",
        "tools/validation/openq4_validate.py",
    },
    "0007-retained-4k-perf.patch": {
        "src/ui/RetainedUI.cpp",
        "src/ui/retained/Runtime.cpp",
        "src/ui/retained/VectorElement.cpp",
        "src/ui/retained/Runtime.h",
    },
    "0008-proto285-browser-connect.patch": {
        "src/framework/FileSystem.cpp",
        "src/framework/Session_menu.cpp",
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncClient.h",
        "src/framework/async/AsyncNetwork.cpp",
        "src/framework/async/AsyncNetwork.h",
        "src/framework/async/ServerScan.cpp",
        "src/framework/async/ServerScan.h",
    },
    "0009-proto285-pure.patch": {
        "src/framework/DeclManager.cpp",
        "src/framework/FileSystem.cpp",
        "src/framework/FileSystem.h",
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncClient.h",
        "src/framework/declManager.h",
    },
    "0010-proto285-channel-messages.patch": {
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncClient.h",
        "src/framework/async/AsyncNetwork.cpp",
        "src/framework/async/AsyncNetwork.h",
        "src/framework/async/MsgChannel.cpp",
        "src/framework/async/MsgChannel.h",
    },
    "0011-proto285-runtime-tick.patch": {
        "src/framework/Common.cpp",
        "src/framework/Common.h",
        "src/framework/Session.cpp",
        "src/framework/Session_menu.cpp",
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncServer.cpp",
        "src/framework/async/NetworkSystem.cpp",
        "src/framework/async/NetworkSystem.h",
        "src/game/Game_local.cpp",
        "src/game/Game_network.cpp",
        "src/game/Player.cpp",
        "src/game/gamesys/SysCvar.cpp",
        "src/game/vehicle/VehicleParts.cpp",
    },
    "0012-proto285-game-live.patch": {
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/NetworkSystem.cpp",
        "src/framework/async/NetworkSystem.h",
        "src/framework/async/RetailNetDemo.cpp",
        "src/framework/async/RetailNetDemo.h",
        "src/game/Game_local.cpp",
        "src/game/Game_local.h",
        "src/game/Game_network.cpp",
        "src/game/MultiplayerGame.cpp",
        "src/game/Player.cpp",
        "src/game/mp/IdentityHost.cpp",
        "src/game/mp/MapDatabaseHost.cpp",
    },
    "0013-proto285-q4max-duel240.patch": {
        "src/framework/DeclManager.cpp",
        "src/framework/FileSystem.cpp",
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncClient.h",
        "src/framework/async/MultiViewDemo.cpp",
        "src/framework/async/RetailNetDemo.cpp",
        "src/framework/declManager.h",
        "src/game/Game_local.cpp",
        "src/game/Game_local.h",
        "src/game/Game_network.cpp",
        "src/game/MultiplayerGame.cpp",
        "src/game/Player.cpp",
        "src/game/Projectile.cpp",
        "src/game/mp/Duel.cpp",
        "src/game/mp/Duel.h",
        "src/game/mp/GameState.cpp",
        "src/game/mp/GameState.h",
    },
    "0014-proto285-retained-ui-osmask.patch": {
        "src/framework/FileSystem.cpp",
        "src/framework/Session_menu.cpp",
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncClient.h",
        "src/game/MultiplayerGame.cpp",
    },
    "0015-proto285-auto-download.patch": {
        "src/framework/FileSystem.cpp",
        "src/framework/FileSystem.h",
        "src/framework/Session_menu.cpp",
        "src/framework/async/AsyncClient.cpp",
        "src/framework/async/AsyncClient.h",
        "src/sys/posix/posix_update.cpp",
        "src/sys/sys_update.h",
    },
    "0016-retained-ui-competitive-240.patch": {
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/framework/Session.cpp",
        "src/framework/Session_menu.cpp",
        "src/game/Player.cpp",
        "src/game/gamesys/SysCvar.cpp",
        "src/game/gamesys/SysCvar.h",
        "src/game/mp/match/MatchControlLocalization.cpp",
        "src/game/mp/match/MatchRules.cpp",
        "src/game/mp/match/MatchRules.h",
        "src/ui/UserInterfaceRetained.cpp",
        "tools/ui/retained_create_server.py",
        "tools/ui/retained_game.py",
        "tools/ui/retained_tooltips.py",
    },
    "0017-metalfx-dynamic-res-no-rt.patch": {
        "src/game/Game_local.cpp",
        "src/game/PlayerView.cpp",
        "content/baseoq4/pak0/guis/menu/settings/system.gui",
        "src/game/Game_render.cpp",
        "src/renderer/RenderSystem.cpp",
        "src/renderer/RenderSystem.h",
        "src/renderer/TemporalPresentation.cpp",
        "src/ui/UserInterfaceRetained.cpp",
        "tools/tests/native/UiSystemPresetRuntimeTest.cpp",
        "tools/tests/ui_system_settings_host.py",
        "tools/ui/capture_retained_screens.py",
        "tools/ui/retained_system.py",
        "tools/ui/retained_tooltips.py",
    },
    "0018-retained-combat.patch": {
        "tools/tests/retained_view_effects.py",
        "src/game/CombatProfile.h",
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/framework/Session.cpp",
        "src/framework/Session_menu.cpp",
        "src/game/ClassicLights.cpp",
        "src/game/Entity.cpp",
        "src/game/Game_local.cpp",
        "src/game/Game_network.cpp",
        "src/game/Player.cpp",
        "src/game/Player.h",
        "src/game/Projectile.cpp",
        "src/game/client/ClientModel.cpp",
        "src/game/gamesys/RetainedViewEffects.inl",
        "src/game/gamesys/SysCvar.cpp",
        "src/game/gamesys/SysCvar.h",
        "src/renderer/RenderWorld.h",
        "src/ui/UserInterfaceRetained.cpp",
        "src/ui/retained/Runtime.cpp",
        "tools/ui/retained_game.py",
        "tools/ui/retained_mp_preferences.py",
        "tools/ui/retained_tooltips.py",
    },
    "0019-retained-metal-storage.patch": {
        "content/baseoq4/pak0/guis/mainmenu.gui",
        "content/baseoq4/pak0/guis/menu/settings/game.gui",
        "content/baseoq4/pak0/guis/menu/settings/game_hovers.gui",
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "docs/dev/settings-menu-registry.json",
        "src/framework/Session_menu.cpp",
        "src/framework/UserStorage.cpp",
        "src/ui/RenderingSettings.cpp",
        "tools/tests/async_rcon_verify_contract.py",
        "tools/tests/native/UiChoiceScrollRuntimeTest.cpp",
        "tools/tests/native/UiRetainedScreensTest.cpp",
        "tools/tests/native/UiSystemPresetRuntimeTest.cpp",
        "tools/tests/native/UiSystemRenderOptionsTest.cpp",
        "tools/tests/settings_menu_coverage.py",
        "tools/tests/ui_rendering_settings.py",
        "tools/tests/ui_retained_gate.py",
        "tools/ui/build_retained_screens.py",
        "tools/ui/capture_retained_screens.py",
        "tools/ui/retained_game.py",
        "tools/ui/retained_notices.py",
        "tools/ui/retained_settings_rows.py",
        "tools/ui/retained_system.py",
        "tools/ui/retained_tooltips.py",
        "tools/ui/retained_touch.py",
    },
    "0020-sdl3-macos-focus-and-layout-digits.patch": {
        "src/sys/sdl3/sdl3_backend.cpp",
    },
    "0021-remastered-mp-scoreboard-and-hide-classic-ui.patch": {
        "src/game/MultiplayerGame.h",
        "tools/tests/native/UiRemasteredHudChecks.inl",
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/game/Item.cpp",
        "src/game/MultiplayerGame.cpp",
        "src/game/mp/stats/StatManager.cpp",
        "src/game/mp/stats/StatManager.h",
        "tools/ui/remastered_hud_scoreboard.py",
        "tools/ui/retained_game.py",
    },
    "0023-metalfx-hysteresis.patch": {
        "src/renderer/TemporalPresentation.cpp",
        "src/renderer/TemporalPresentationCore.h",
        "tools/tests/native/TemporalPresentationCoreTest.cpp",
    },
    "0022-mp-persistent-weapon-strip.patch": {
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/framework/DeclEntityDef.cpp",
        "src/framework/declEntityDef.h",
        "src/game/Player.cpp",
        "src/game/Player.h",
        "src/ui/RetainedHud.cpp",
        "src/ui/UserInterfaceRetained.cpp",
        "tools/tests/native/UiRemasteredHudChecks.inl",
        "tools/tests/native/UiRetainedScreensTest.cpp",
        "tools/ui/build_remastered_hud.py",
        "tools/ui/remastered_hud_groups.py",
        "tools/ui/retained_game.py",
        "tools/ui/retained_mp_preferences.py",
        "tools/ui/retained_settings_rows.py",
        "tools/ui/retained_tooltips.py",
    },
    "0024-mp-hud-layout-editor.patch": {
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/framework/Session.cpp",
        "src/framework/Session_menu.cpp",
        "src/game/Game_local.cpp",
        "src/game/MultiplayerGame.cpp",
        "src/game/MultiplayerGame.h",
        "src/game/Player.cpp",
        "src/ui/HudEditor.h",
        "src/ui/HudEditor.inl",
        "src/ui/RetainedHud.cpp",
        "src/ui/RetainedUI.cpp",
        "src/ui/UserInterfaceRetained.cpp",
        "src/ui/retained/HudPlacement.h",
        "src/ui/retained/Runtime.cpp",
        "tools/tests/native/UiRemasteredHudChecks.inl",
        "tools/tests/native/UiRetainedScreensTest.cpp",
        "tools/ui/build_remastered_hud.py",
        "tools/ui/hud_editor.py",
        "tools/ui/remastered_hud_groups.py",
        "tools/ui/remastered_hud_mp.py",
        "tools/ui/retained_game.py",
        "tools/ui/retained_mp_preferences.py",
        "tools/ui/retained_tooltips.py",
    },
    "0025-hud-editor-polish.patch": {
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/ui/HudEditor.inl",
        "src/ui/RetainedHud.cpp",
        "src/ui/retained/HudPlacement.h",
        "tools/tests/native/UiRemasteredHudChecks.inl",
        "tools/ui/hud_editor.py",
        "tools/ui/remastered_hud_competitive.py",
        "tools/ui/remastered_hud_groups.py",
        "tools/ui/remastered_hud_mp.py",
        "tools/ui/remastered_hud_strings.py",
    },
    "0026-hud-editor-grid-size.patch": {
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/ui/HudEditor.inl",
        "src/ui/retained/HudPlacement.h",
        "tools/tests/native/UiRemasteredHudChecks.inl",
        "tools/ui/hud_editor.py",
    },
    "0027-pro-duel-bot.patch": {
        "content/baseoq4/pak0/botfiles/characters/kestrel.bot",
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/framework/Session.cpp",
        "src/framework/Session_menu.cpp",
        "src/framework/async/AsyncNetwork.cpp",
        "src/game/Actor.cpp",
        "src/game/Entity.cpp",
        "src/game/Item.cpp",
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/BotCharacter.cpp",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/NavMesh.cpp",
        "src/game/bots/NavMesh.h",
        "src/ui/UserInterfaceRetained.cpp",
        "tools/ui/retained_create_server.py",
        "tools/ui/retained_tooltips.py",
    },
    "0031-q4max-ndmo85-playback.patch": {
        "src/framework/async/MultiViewDemo.cpp",
        "src/framework/async/RetailNetDemo.cpp",
        "src/framework/async/RetailNetDemo.h",
        "src/game/Game_network.cpp",
    },
    "0030-hud-editor-split-clock-autorecord.patch": {
        "content/baseoq4/pak0/strings/brazilian_openq4.lang",
        "content/baseoq4/pak0/strings/czech_openq4.lang",
        "content/baseoq4/pak0/strings/english_openq4.lang",
        "content/baseoq4/pak0/strings/french_openq4.lang",
        "content/baseoq4/pak0/strings/german_openq4.lang",
        "content/baseoq4/pak0/strings/hungarian_openq4.lang",
        "content/baseoq4/pak0/strings/italian_openq4.lang",
        "content/baseoq4/pak0/strings/polish_openq4.lang",
        "content/baseoq4/pak0/strings/russian_openq4.lang",
        "content/baseoq4/pak0/strings/spanish_openq4.lang",
        "content/baseoq4/pak0/strings/turkish_openq4.lang",
        "content/baseoq4/pak0/strings/ukrainian_openq4.lang",
        "src/framework/Session_menu.cpp",
        "src/framework/async/MultiViewDemo.cpp",
        "src/game/MultiplayerGame.cpp",
        "src/game/MultiplayerGame.h",
        "src/game/mp/AutoActionHost.cpp",
        "src/ui/HudEditor.inl",
        "src/ui/RetainedHud.cpp",
        "src/ui/retained/HudPlacement.h",
        "tools/tests/native/UiRemasteredHudChecks.inl",
        "tools/ui/hud_editor.py",
        "tools/ui/remastered_hud_competitive.py",
        "tools/ui/remastered_hud_groups.py",
        "tools/ui/remastered_hud_mp.py",
    },
    "0029-kestrel-v3-human-movement.patch": {
        "src/game/bots/Bot.cpp",
        "src/game/bots/Bot.h",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelRankerWeights.inc",
        "src/game/bots/NavMesh.cpp",
        "src/game/bots/NavMesh.h",
    },
    "0028-kestrel-v2-strategy-ranker.patch": {
        "src/game/bots/Bot.cpp",
        "src/game/bots/Duel.h",
        "src/game/bots/Duel.inc",
        "src/game/bots/DuelRanker.h",
        "src/game/bots/DuelRankerWeights.inc",
        "src/game/bots/NavMesh.cpp",
        "src/game/bots/NavMesh.h",
    },
}

GENERATED_UI_FILES = {
    "content/baseoq4/pak0/guis/hud/hud_editor.rui",
    "content/baseoq4/pak0/guis/hud/remastered_mp.rui",
    "content/baseoq4/pak0/guis/hud/remastered_marine.rui",
    "content/baseoq4/pak0/guis/hud/remastered_scoreboard.rui",
    "content/baseoq4/pak0/guis/menu/arena.rui",
    "content/baseoq4/pak0/guis/menu/arena_pause.rui",
    "content/baseoq4/pak0/guis/menu/campaign_skill.rui",
    "content/baseoq4/pak0/guis/menu/campaigns.rui",
    "content/baseoq4/pak0/guis/menu/createserver.rui",
    "content/baseoq4/pak0/guis/menu/credits.rui",
    "content/baseoq4/pak0/guis/menu/demos.rui",
    "content/baseoq4/pak0/guis/menu/joingame.rui",
    "content/baseoq4/pak0/guis/menu/loadgame.rui",
    "content/baseoq4/pak0/guis/menu/mp_preferences.rui",
    "content/baseoq4/pak0/guis/menu/multiplayer.rui",
    "content/baseoq4/pak0/guis/menu/pause.rui",
    "content/baseoq4/pak0/guis/menu/pause_strogg.rui",
    "content/baseoq4/pak0/guis/menu/restartlevel.rui",
    "content/baseoq4/pak0/guis/menu/restartmenu.rui",
    "content/baseoq4/pak0/guis/menu/savegame.rui",
    "content/baseoq4/pak0/guis/menu/settings.rui",
    "content/baseoq4/pak0/guis/menu/settings/audio.rui",
    "content/baseoq4/pak0/guis/menu/settings/controls.rui",
    "content/baseoq4/pak0/guis/menu/settings/game.rui",
    "content/baseoq4/pak0/guis/menu/settings/system.rui",
    "content/baseoq4/pak0/guis/menu/singleplayer.rui",
    "content/baseoq4/pak0/guis/menu/title.rui",
    "content/baseoq4/pak0/guis/menu/touch/arena.rui",
    "content/baseoq4/pak0/guis/menu/touch/audio.rui",
    "content/baseoq4/pak0/guis/menu/touch/controls.rui",
    "content/baseoq4/pak0/guis/menu/touch/createserver.rui",
    "content/baseoq4/pak0/guis/menu/touch/credits.rui",
    "content/baseoq4/pak0/guis/menu/touch/demos.rui",
    "content/baseoq4/pak0/guis/menu/touch/game.rui",
    "content/baseoq4/pak0/guis/menu/touch/joingame.rui",
    "content/baseoq4/pak0/guis/menu/touch/loadgame.rui",
    "content/baseoq4/pak0/guis/menu/touch/mp_preferences.rui",
    "content/baseoq4/pak0/guis/menu/touch/multiplayer.rui",
    "content/baseoq4/pak0/guis/menu/touch/savegame.rui",
    "content/baseoq4/pak0/guis/menu/touch/system.rui",
    "content/baseoq4/pak3/guis/menu/loadgame_awakening.rui",
    "content/baseoq4/pak3/guis/menu/pause_awakening.rui",
    "content/baseoq4/pak3/guis/menu/restartlevel_awakening.rui",
    "content/baseoq4/pak3/guis/menu/savegame_awakening.rui",
    "content/baseoq4/pak3/guis/menu/settings/audio_awakening.rui",
    "content/baseoq4/pak3/guis/menu/settings/controls_awakening.rui",
    "content/baseoq4/pak3/guis/menu/settings/game_awakening.rui",
    "content/baseoq4/pak3/guis/menu/settings/system_awakening.rui",
    "content/baseoq4/pak3/guis/menu/settings_awakening.rui",
    "content/baseoq4/pak3/guis/menu/touch/audio_awakening.rui",
    "content/baseoq4/pak3/guis/menu/touch/controls_awakening.rui",
    "content/baseoq4/pak3/guis/menu/touch/game_awakening.rui",
    "content/baseoq4/pak3/guis/menu/touch/system_awakening.rui",
}

actual_patches = sorted(p.name for p in patch_dir.glob("*.patch") if p.is_file())
expected_patches = sorted(DECLARED_PATCHES.keys())
if actual_patches != expected_patches:
    extra = sorted(set(actual_patches) - set(expected_patches))
    missing = sorted(set(expected_patches) - set(actual_patches))
    sys.stderr.write(
        f"[check-q4m-patches] FAIL patch inventory mismatch: extra={extra} missing={missing}\n"
    )
    sys.exit(1)

# Cross-check union against Q4M_PATCH_ALLOWLIST in scripts/q4-metal.zsh
script_txt = q4_script.read_text(encoding="utf-8")
m = re.search(r"typeset -a Q4M_PATCH_ALLOWLIST=\((.*?)\)", script_txt, re.S)
if not m:
    sys.stderr.write("[check-q4m-patches] FAIL could not parse Q4M_PATCH_ALLOWLIST from scripts/q4-metal.zsh\n")
    sys.exit(1)
script_allowlist = set(re.findall(r"[^\s]+", m.group(1)))
union_allowlist = set().union(*DECLARED_PATCHES.values())
if script_allowlist != union_allowlist:
    sys.stderr.write(
        f"[check-q4m-patches] FAIL Q4M_PATCH_ALLOWLIST drift: "
        f"only_in_script={sorted(script_allowlist - union_allowlist)} "
        f"only_in_patches={sorted(union_allowlist - script_allowlist)}\n"
    )
    sys.exit(1)

m_gen = re.search(r"typeset -a Q4M_GENERATED_UI_FILES=\((.*?)\)", script_txt, re.S)
if not m_gen:
    sys.stderr.write("[check-q4m-patches] FAIL could not parse Q4M_GENERATED_UI_FILES from scripts/q4-metal.zsh\n")
    sys.exit(1)
script_gen = set(re.findall(r"[^\s]+", m_gen.group(1)))
if script_gen != GENERATED_UI_FILES:
    sys.stderr.write(
        f"[check-q4m-patches] FAIL Q4M_GENERATED_UI_FILES drift: "
        f"only_in_script={sorted(script_gen - GENERATED_UI_FILES)} "
        f"only_in_checker={sorted(GENERATED_UI_FILES - script_gen)}\n"
    )
    sys.exit(1)

# Verify each patch's touched files via git apply --numstat and apply cleanly in order
# against a temporary detached worktree at the pinned commit (never mutating work/q4m/src).
env = {**os.environ, "GIT_NO_LAZY_FETCH": "1"}

def run_git(repo, *args):
    res = subprocess.run(
        ["git", "-C", str(repo), *args],
        text=True,
        capture_output=True,
        env=env,
    )
    if res.returncode != 0:
        sys.stderr.write(f"[check-q4m-patches] git {' '.join(args)} failed:\n{res.stderr}\n")
        sys.exit(1)
    return res.stdout

with tempfile.TemporaryDirectory(prefix="q4m-patch-check-") as tmp:
    wt = pathlib.Path(tmp) / "wt"
    run_git(src, "worktree", "add", "--detach", "--no-checkout", str(wt), pin)
    try:
        # Mirror sparse-checkout patterns so checkout never fetches excluded packs.
        sparse_src = src / ".git" / "info" / "sparse-checkout"
        if sparse_src.is_file():
            wt_git_dir = pathlib.Path(run_git(wt, "rev-parse", "--git-dir").strip())
            if not wt_git_dir.is_absolute():
                wt_git_dir = (wt / wt_git_dir).resolve()
            (wt_git_dir / "info").mkdir(parents=True, exist_ok=True)
            (wt_git_dir / "info" / "sparse-checkout").write_bytes(sparse_src.read_bytes())
        run_git(wt, "-c", "advice.detachedHead=false", "checkout", "--detach", pin)

        for name in actual_patches:
            pfile = patch_dir / name
            numstat = run_git(wt, "apply", "--numstat", str(pfile))
            touched = {
                line.split("\t", 2)[2].strip()
                for line in numstat.splitlines()
                if line.strip()
            }
            if not touched:
                sys.stderr.write(f"[check-q4m-patches] FAIL empty patch: {name}\n")
                sys.exit(1)
            allowed = DECLARED_PATCHES[name]
            extra = sorted(touched - allowed)
            missing = sorted(allowed - touched)
            if extra or missing:
                sys.stderr.write(
                    f"[check-q4m-patches] FAIL {name} file allowlist mismatch: "
                    f"undeclared={extra} unused_declared={missing}\n"
                )
                sys.exit(1)
            run_git(wt, "apply", "--index", str(pfile))
            print(f"[check-q4m-patches] ok: {name} ({len(touched)} files)")

        subprocess.run([sys.executable, str(q4_script.with_name("test-q4-mvd-weapon.py")), str(wt)], check=True)
        gen = subprocess.run(
            [sys.executable, str(wt / "tools" / "ui" / "build_retained_screens.py")],
            text=True,
            capture_output=True,
            env=env,
        )
        if gen.returncode != 0:
            sys.stderr.write(f"[check-q4m-patches] FAIL build_retained_screens.py:\n{gen.stderr}\n")
            sys.exit(1)
        chk = subprocess.run(
            [sys.executable, str(wt / "tools" / "ui" / "build_retained_screens.py"), "--check"],
            text=True,
            capture_output=True,
            env=env,
        )
        if chk.returncode != 0:
            sys.stderr.write(f"[check-q4m-patches] FAIL build_retained_screens.py --check:\n{chk.stderr}\n")
            sys.exit(1)
        hud = [sys.executable, str(wt / "tools/ui/build_remastered_hud.py"), "--only", "remastered_scoreboard.rui", "--only", "remastered_mp.rui", "--only", "hud_editor.rui", "--only", "remastered_marine.rui"]
        subprocess.run(hud, cwd=wt, env=env, check=True)
        subprocess.run([*hud, "--check"], cwd=wt, env=env, check=True)
        unsupported = re.compile(rb"vr_|vrProfile|vrSetup|game_vr|-vr-profile-badge|rayTracing|r_hdrOutput|settings_hdr|hdrCalibration|vulkan|settings_backend|r_vk", re.I)
        for screen in (wt / "content").rglob("*"):
            if screen.suffix not in (".rui", ".gui"):
                continue
            match = unsupported.search(screen.read_bytes())
            if match:
                sys.exit(f"[check-q4m-patches] unsupported {match[0]!r} in {screen.relative_to(wt)}")
        run_git(wt, "add", "-N", "content/baseoq4/pak0/guis/hud/hud_editor.rui")
        gen_diff = {
            line.strip()
            for line in run_git(wt, "diff", "--name-only").splitlines()
            if line.strip()
        }
        if gen_diff != GENERATED_UI_FILES:
            sys.stderr.write(
                f"[check-q4m-patches] FAIL generated UI files mismatch: "
                f"extra={sorted(gen_diff - GENERATED_UI_FILES)} "
                f"missing={sorted(GENERATED_UI_FILES - gen_diff)}\n"
            )
            sys.exit(1)
        print(f"[check-q4m-patches] ok: build_retained_screens.py ({len(gen_diff)} .rui files)")
    finally:
        subprocess.run(
            ["git", "-C", str(src), "worktree", "remove", "--force", str(wt)],
            env=env,
            capture_output=True,
        )
        subprocess.run(
            ["git", "-C", str(src), "worktree", "prune"],
            env=env,
            capture_output=True,
        )

print(
    f"[check-q4m-patches] ok: {len(actual_patches)} patches applied cleanly to {pin[:8]} "
    f"({len(union_allowlist)} unique files)"
)
PY
