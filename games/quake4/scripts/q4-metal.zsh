#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
SHARED="${ROOT:h}/shared"
[[ -z "${QOM_LOGS:-}" ]] || export QL_LOGS="$QOM_LOGS"
if [[ -f "${0:A:h}/common.zsh" ]]; then
  source "${0:A:h}/common.zsh"
else
  source "$SHARED/scripts/common.zsh"
fi
setopt extendedglob
zmodload -F zsh/stat b:zstat 2>/dev/null || true
zmodload zsh/system

OPENQ4_URL="https://github.com/themuffinator/openQ4.git"
OPENQ4_COMMIT="a7de5978281600b10821c805e38d9af1ff769cb9"

SDL3_VER="3.4.18"
SDL3_URL="https://github.com/libsdl-org/SDL/releases/download/release-${SDL3_VER}/SDL3-${SDL3_VER}.tar.gz"
SDL3_SHA256="9c75cf16330322c217dedd2e0609f1124f1b54b8633e763467b4684d0f4334a3"

OPENAL_VER="1.25.2"
OPENAL_URL="https://github.com/kcat/openal-soft/archive/refs/tags/${OPENAL_VER}.tar.gz"
OPENAL_SHA256="fb27e5839aa11f0e5b9d33756965291fad5d6909ab928ea1f796f4a1a6877894"

OPENQ4_015_UPDATE_URL="https://github.com/themuffinator/openQ4/releases/download/v0.15.0/openq4-0.15.0-linux-x64-update.tar.xz"
OPENQ4_015_UPDATE_SHA256="6c31179f19b004d5bf17fcb04a845c686019e1bb1b61bbe58c11ab5af094f07d"
OPENQ4_015_PAK0_SHA256="78b5aa5e7d4b24f7dda3a2c50c4a013e71b9b96e37c3171df81190204cd48feb"

UNAME_S="$(uname -s)"
UNAME_M="$(uname -m)"
if [[ "$UNAME_S" == Linux ]]; then
  Q4M_PLATFORM="linux-${UNAME_M}"
  Q4M_ARCH_TAG="x64"
  [[ "$UNAME_M" == aarch64 ]] && Q4M_ARCH_TAG="arm64"
  Q4M_MOD_EXT="so"
  Q4M_DEFAULT_BACKEND="null"
elif [[ "$UNAME_S" == Darwin ]]; then
  export MACOSX_DEPLOYMENT_TARGET=15.0
  Q4M_PLATFORM="darwin-${UNAME_M}"
  Q4M_ARCH_TAG="arm64"
  [[ "$UNAME_M" == x86_64 ]] && Q4M_ARCH_TAG="x64"
  Q4M_MOD_EXT="dylib"
  Q4M_DEFAULT_BACKEND="metal"
else
  print -r -- "[q4-metal] unsupported host: $UNAME_S $UNAME_M" >&2
  exit 1
fi

Q4M_WORK="${Q4M_WORK:-$WORK/q4m}"
Q4M_SRC="${Q4M_SRC:-$Q4M_WORK/src}"
Q4M_CACHE_DIR="${Q4M_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/q4-metal}"
Q4M_CACHE_DIR="${Q4M_CACHE_DIR:A}"
Q4M_DEPS_STAMP="platform=${Q4M_PLATFORM};sdl3=${SDL3_VER}:${SDL3_SHA256};openal=${OPENAL_VER}:${OPENAL_SHA256}"
[[ "$UNAME_S" != Darwin ]] || Q4M_DEPS_STAMP+=";macos=$MACOSX_DEPLOYMENT_TARGET"
Q4M_DEPS_TARBALLS="$Q4M_CACHE_DIR/tarballs"
Q4M_DEPS_BUILD="$Q4M_WORK/deps/build-${Q4M_PLATFORM}"
case "${1:-}" in
  deps|build|audit|smoke|soak*|shot|focus-check|ab|bundle*|verify|verify-mac|status)
    deps_hash="$(print -rn -- "$Q4M_DEPS_STAMP" | sha256_of -)"
    Q4M_DEPS="${Q4M_DEPS:-$Q4M_CACHE_DIR/deps/$deps_hash}" ;;
esac
Q4M_BUILD="${Q4M_BUILD:-$Q4M_WORK/build/${Q4M_PLATFORM}}"
Q4M_FIXTURE="${Q4M_FIXTURE:-$Q4M_WORK/fixture}"
Q4M_LOGS="${Q4M_LOGS:-${QL_LOGS:-$Q4M_WORK/logs}}"
Q4M_SHOTS="${Q4M_SHOTS:-$Q4M_WORK/shots}"
Q4M_JOBS="${Q4M_JOBS:-4}"
Q4M_BACKEND="${Q4M_BACKEND:-$Q4M_DEFAULT_BACKEND}"
Q4M_PATCH_DIR="$ROOT/patches/openq4"
Q4M_OVERLAY_DIR="$ROOT/q4mtl"

Q4M_RELEASE=0
if [[ -z "${Q4M_APP_VERSION:-}" && -f "$ROOT/scripts/release/quake4-native.zsh" ]]; then
  Q4M_APP_VERSION="$(sed -n 's/^APP_VERSION=//p' "$ROOT/scripts/release/quake4-native.zsh" | head -1)"
fi
Q4M_APP_VERSION="${Q4M_APP_VERSION:-1.1.0}"
if [[ "${Q4M_BUNDLE:-}" == app ]]; then
  Q4M_BUNDLE=shared
  Q4M_RELEASE=1
  Q4M_BUNDLE_ID="${Q4M_BUNDLE_ID:-cz.jandrly.quake4native}"
  Q4M_BUNDLE_NAME="${Q4M_BUNDLE_NAME:-Quake 4 Native}"
  Q4M_APP="${Q4M_APP:-$Q4M_WORK/dist/$Q4M_BUNDLE_NAME.app}"
  [[ "$Q4M_APP_VERSION" == <->.<->.<-> ]] || { print -r -- "[q4-metal] Q4M_APP_VERSION is not a version (1.0.0): '$Q4M_APP_VERSION'" >&2; exit 1; }
fi
Q4M_BUNDLE_ID="${Q4M_BUNDLE_ID:-cz.jandrly.quake4native}"
Q4M_BUNDLE_NAME="${Q4M_BUNDLE_NAME:-Quake 4 Native}"
Q4M_APP="${${Q4M_APP:-$Q4M_WORK/$Q4M_BUNDLE_NAME.app}:A}"
Q4M_STORE="${Q4M_STORE:-$Q4M_WORK/data}"
Q4M_HOME="${Q4M_HOME:-$Q4M_WORK/home}"
Q4M_DEPOT_COPY="$Q4M_STORE/depot"
Q4M_STEAM_COPY="$Q4M_STORE/steam"
Q4M_IMPORTED="$Q4M_STORE/imported"
Q4M_CURRENT="$Q4M_STORE/current"
Q4M_SOURCE_CONF="$Q4M_STORE/source.conf"
Q4M_CONFIG_CONF="$Q4M_WORK/config.conf"
Q4M_PREFS_CONF="$Q4M_WORK/prefs.conf"
Q4M_BUSY="$Q4M_STORE/busy"
Q4M_SIGN_IDENTITY="${Q4M_SIGN_IDENTITY:--}"
Q4M_ENTITLEMENTS="${Q4M_ENTITLEMENTS:-$ROOT/scripts/release/quake4-native.entitlements.plist}"
Q4M_STEAM_DEPOT_EXPLICIT=0
if (( ${+Q4M_STEAM_DEPOT} )); then
  Q4M_STEAM_DEPOT_EXPLICIT=1
else
  Q4M_STEAM_DEPOT=""
fi
if [[ "$UNAME_S" == Darwin ]]; then
  Q4M_LAUNCHER_ARCH="-arch arm64 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"
else
  Q4M_LAUNCHER_ARCH=""
fi

typeset -a Q4M_SPARSE_PATTERNS=(
  '/*'
  '!/content/baseoq4/pak1/'
  '!/content/baseoq4/pak2/'
  '/content/baseoq4/pak1/maps/mp/q4dm1.lightgridpack'
  '/content/baseoq4/pak2/gfx/guis/loadscreens/generic.dds'
  '/content/baseoq4/pak2/gfx/guis/loadscreens/generic.tga'
)

typeset -a Q4M_PATCH_ALLOWLIST=(
  content/baseoq4/pak0/botfiles/characters/q4ntum.bot
  src/game/bots/DuelCombat.inc
  src/game/bots/DuelMovement.inc
  src/game/bots/DuelPerception.inc
  src/game/bots/DuelTactics.inc
  src/game/bots/LivePolicy.inc
  src/game/bots/DuelTrace.inc
  src/game/bots/DuelZoneGraph.h
  src/game/bots/DuelZoneGraph.inc
  src/game/bots/DuelOccupancy.h
  src/game/bots/DuelChainPlanner.h
  src/game/bots/DuelMotionLead.h
  src/game/bots/Q4Policy.h
  src/game/bots/brain_v1.cpp
  src/game/bots/brain_v1.h
  src/game/mp/HitFeedback.cpp
  src/ui/HudEditor.h
  src/ui/HudEditor.inl
  src/ui/retained/HudPlacement.h
  tools/ui/hud_editor.py
  tools/ui/remastered_hud_mp.py
  tools/ui/remastered_hud_competitive.py
  tools/ui/remastered_hud_strings.py
  src/framework/DeclEntityDef.cpp
  src/framework/declEntityDef.h
  src/ui/RetainedHud.cpp
  tools/ui/build_remastered_hud.py
  tools/ui/remastered_hud_groups.py
  src/game/MultiplayerGame.h
  tools/tests/native/UiRemasteredHudChecks.inl
  src/game/Item.cpp
  src/game/mp/stats/StatManager.cpp
  src/game/mp/stats/StatManager.h
  tools/ui/remastered_hud_scoreboard.py
  tools/tests/async_rcon_verify_contract.py
  tools/tests/ui_retained_gate.py
  content/baseoq4/pak0/guis/mainmenu.gui
  content/baseoq4/pak0/guis/menu/settings/game.gui
  content/baseoq4/pak0/guis/menu/settings/game_hovers.gui
  docs/dev/settings-menu-registry.json
  src/framework/UserStorage.cpp
  src/ui/RenderingSettings.cpp
  tools/tests/native/UiChoiceScrollRuntimeTest.cpp
  tools/tests/native/UiRetainedScreensTest.cpp
  tools/tests/native/UiSystemRenderOptionsTest.cpp
  tools/tests/ui_rendering_settings.py
  tools/ui/build_retained_screens.py
  tools/ui/retained_notices.py
  tools/ui/retained_settings_rows.py
  tools/ui/retained_touch.py
  tools/tests/retained_view_effects.py
  src/game/CombatProfile.h
  tools/ui/retained_mp_preferences.py
  src/renderer/RenderWorld.h
  src/game/gamesys/RetainedViewEffects.inl
  src/game/client/ClientModel.cpp
  src/game/Entity.cpp
  src/game/ClassicLights.cpp
  tools/ui/retained_system.py
  tools/ui/capture_retained_screens.py
  tools/tests/native/UiSystemPresetRuntimeTest.cpp
  tools/tests/ui_system_settings_host.py
  src/game/Game_render.cpp
  src/game/PlayerView.cpp
  content/baseoq4/pak0/guis/menu/settings/system.gui
  content/baseoq4/pak0/strings/brazilian_openq4.lang
  content/baseoq4/pak0/strings/czech_openq4.lang
  content/baseoq4/pak0/strings/english_openq4.lang
  content/baseoq4/pak0/strings/french_openq4.lang
  content/baseoq4/pak0/strings/german_openq4.lang
  content/baseoq4/pak0/strings/hungarian_openq4.lang
  content/baseoq4/pak0/strings/italian_openq4.lang
  content/baseoq4/pak0/strings/polish_openq4.lang
  content/baseoq4/pak0/strings/russian_openq4.lang
  content/baseoq4/pak0/strings/spanish_openq4.lang
  content/baseoq4/pak0/strings/turkish_openq4.lang
  content/baseoq4/pak0/strings/ukrainian_openq4.lang
  meson.build
  meson_options.txt
  src/framework/Common.cpp
  src/framework/Common.h
  src/framework/DeclManager.cpp
  src/framework/FileSystem.cpp
  src/framework/FileSystem.h
  src/framework/Session.cpp
  src/framework/Session_menu.cpp
  src/framework/async/AsyncClient.cpp
  src/framework/async/AsyncClient.h
  src/framework/async/AsyncNetwork.cpp
  src/framework/async/AsyncNetwork.h
  src/framework/async/AsyncServer.cpp
  src/framework/async/MsgChannel.cpp
  src/framework/async/MsgChannel.h
  src/framework/VideoCapture.cpp
  src/framework/VideoCapture.h
  src/framework/async/MultiViewDemo.cpp
  src/framework/async/NetworkSystem.cpp
  src/framework/async/NetworkSystem.h
  src/framework/async/RetailNetDemo.cpp
  src/framework/async/RetailNetDemo.h
  src/framework/async/ServerScan.cpp
  src/framework/async/ServerScan.h
  src/framework/declManager.h
  src/game/Game_local.cpp
  src/game/Game_local.h
  src/game/DemoTelemetry.inc
  src/game/Game_network.cpp
  src/game/MultiplayerGame.cpp
  src/game/Player.cpp
  src/game/Player.h
  src/game/Projectile.cpp
  src/game/Weapon.cpp
  src/game/gamesys/SysCvar.cpp
  src/game/gamesys/SysCvar.h
  src/game/mp/Duel.cpp
  src/game/mp/Duel.h
  src/game/mp/AutoActionHost.cpp
  src/game/mp/GameState.cpp
  src/game/mp/GameState.h
  src/game/mp/HitSounds.cpp
  src/game/mp/IdentityHost.cpp
  src/game/mp/MapDatabaseHost.cpp
  src/game/mp/match/MatchControlLocalization.cpp
  src/game/mp/match/MatchRules.cpp
  src/game/mp/match/MatchRules.h
  src/game/vehicle/VehicleParts.cpp
  src/renderer/ImageManager.cpp
  src/renderer/Image_load.cpp
  src/renderer/Interaction.cpp
  src/renderer/Material.cpp
  src/renderer/ModelDecal.cpp
  src/renderer/Model_md5r.cpp
  src/renderer/ModernClusteredLighting.cpp
  src/renderer/ModernShadowPlanner.cpp
  src/renderer/RenderModuleAPI.h
  src/renderer/RenderSystem.cpp
  src/renderer/RenderSystem.h
  src/renderer/RenderSystem_init.cpp
  src/renderer/RendererBackendHooks.h
  src/renderer/RendererConsumedPolicy.cpp
  src/renderer/RendererGLModule.cpp
  src/renderer/RendererMetrics.cpp
  src/renderer/RendererModule.cpp
  src/renderer/RendererModule.h
  src/renderer/RendererResourceSettings.cpp
  src/renderer/SavePreviewCapture.cpp
  src/renderer/SavePreviewCapture.h
  src/renderer/TemporalPresentation.cpp
  src/renderer/TemporalPresentationCore.h
  tools/tests/native/TemporalPresentationCoreTest.cpp
  src/renderer/VertexCache.cpp
  src/renderer/qgl.h
  src/renderer/tr_light.cpp
  src/renderer/tr_local.h
  src/renderer/tr_rendertools.cpp
  src/sys/linux/local.h
  src/sys/macos/macos_compat.mm
  src/sys/macos/macos_misc.mm
  src/sys/posix/posix_syscon.cpp
  src/sys/posix/posix_update.cpp
  src/sys/sdl3/sdl3_backend.cpp
  src/sys/sys_update.h
  src/ui/RetainedUI.cpp
  src/ui/SettingsDisplayService.cpp
  src/ui/UserInterfaceRetained.cpp
  src/ui/retained/Runtime.cpp
  src/ui/retained/Runtime.h
  tools/build/meson_sources.py
  tools/tests/fatal_error_startup_safety.py
  tools/tests/level_load_cache.py
  tools/tests/material_hit_map_lifetime.py
  tools/tests/openxr_vr_contract.py
  tools/tests/pure_image_cache_eviction_contract.py
  tools/tests/renderer_gpu_frame_timing.py
  tools/tests/renderer_mp_flat_items.py
  tools/tests/renderer_pbr_materials.py
  tools/tests/renderer_settings_reports.py
  tools/tests/renderer_temporal_presentation.py
  tools/tests/renderer_vid_restart_route.py
  tools/tests/renderer_vulkan_md5r_compatibility.py
  tools/tests/renderer_vulkan_shadow_compatibility.py
  tools/tests/renderer_vulkan_static_geometry.py
  tools/tests/sdl3_strict_window.py
  tools/tests/settings_menu_coverage.py
  tools/tests/ui_retained_atlas.py
  tools/tests/video_capture_contract.py
  tools/ui/retained_create_server.py
  tools/ui/retained_game.py
  tools/ui/retained_tooltips.py
  tools/validation/openq4_validate.py
  content/baseoq4/pak0/botfiles/characters/kestrel.bot
  src/game/Actor.cpp
  src/game/bots/Bot.cpp
  src/game/bots/Bot.h
  src/game/bots/BotCharacter.cpp
  src/game/bots/Duel.h
  src/game/bots/Duel.inc
  src/game/bots/DuelRanker.h
  src/game/bots/DuelRankerWeights.inc
  src/game/bots/NavMesh.cpp
  src/game/bots/NavMesh.h
)

typeset -a Q4M_GENERATED_UI_FILES=(
  content/baseoq4/pak0/guis/hud/hud_editor.rui
  content/baseoq4/pak0/guis/hud/remastered_mp.rui
  content/baseoq4/pak0/guis/hud/remastered_marine.rui
  content/baseoq4/pak0/guis/hud/remastered_scoreboard.rui
  content/baseoq4/pak0/guis/menu/arena.rui
  content/baseoq4/pak0/guis/menu/arena_pause.rui
  content/baseoq4/pak0/guis/menu/campaign_skill.rui
  content/baseoq4/pak0/guis/menu/campaigns.rui
  content/baseoq4/pak0/guis/menu/createserver.rui
  content/baseoq4/pak0/guis/menu/credits.rui
  content/baseoq4/pak0/guis/menu/demos.rui
  content/baseoq4/pak0/guis/menu/joingame.rui
  content/baseoq4/pak0/guis/menu/loadgame.rui
  content/baseoq4/pak0/guis/menu/mp_preferences.rui
  content/baseoq4/pak0/guis/menu/multiplayer.rui
  content/baseoq4/pak0/guis/menu/pause.rui
  content/baseoq4/pak0/guis/menu/pause_strogg.rui
  content/baseoq4/pak0/guis/menu/restartlevel.rui
  content/baseoq4/pak0/guis/menu/restartmenu.rui
  content/baseoq4/pak0/guis/menu/savegame.rui
  content/baseoq4/pak0/guis/menu/settings.rui
  content/baseoq4/pak0/guis/menu/settings/audio.rui
  content/baseoq4/pak0/guis/menu/settings/controls.rui
  content/baseoq4/pak0/guis/menu/settings/game.rui
  content/baseoq4/pak0/guis/menu/settings/system.rui
  content/baseoq4/pak0/guis/menu/singleplayer.rui
  content/baseoq4/pak0/guis/menu/title.rui
  content/baseoq4/pak0/guis/menu/touch/arena.rui
  content/baseoq4/pak0/guis/menu/touch/audio.rui
  content/baseoq4/pak0/guis/menu/touch/controls.rui
  content/baseoq4/pak0/guis/menu/touch/createserver.rui
  content/baseoq4/pak0/guis/menu/touch/credits.rui
  content/baseoq4/pak0/guis/menu/touch/demos.rui
  content/baseoq4/pak0/guis/menu/touch/game.rui
  content/baseoq4/pak0/guis/menu/touch/joingame.rui
  content/baseoq4/pak0/guis/menu/touch/loadgame.rui
  content/baseoq4/pak0/guis/menu/touch/mp_preferences.rui
  content/baseoq4/pak0/guis/menu/touch/multiplayer.rui
  content/baseoq4/pak0/guis/menu/touch/savegame.rui
  content/baseoq4/pak0/guis/menu/touch/system.rui
  content/baseoq4/pak3/guis/menu/loadgame_awakening.rui
  content/baseoq4/pak3/guis/menu/pause_awakening.rui
  content/baseoq4/pak3/guis/menu/restartlevel_awakening.rui
  content/baseoq4/pak3/guis/menu/savegame_awakening.rui
  content/baseoq4/pak3/guis/menu/settings/audio_awakening.rui
  content/baseoq4/pak3/guis/menu/settings/controls_awakening.rui
  content/baseoq4/pak3/guis/menu/settings/game_awakening.rui
  content/baseoq4/pak3/guis/menu/settings/system_awakening.rui
  content/baseoq4/pak3/guis/menu/settings_awakening.rui
  content/baseoq4/pak3/guis/menu/touch/audio_awakening.rui
  content/baseoq4/pak3/guis/menu/touch/controls_awakening.rui
  content/baseoq4/pak3/guis/menu/touch/game_awakening.rui
  content/baseoq4/pak3/guis/menu/touch/system_awakening.rui
)

say() { print -r -- "[q4-metal] $*"; }
die() { print -r -- "[q4-metal] $*" >&2; exit 1; }

run_throttled() {
  if [[ "$UNAME_S" == Linux ]]; then
    nice -n 19 "$@"
  else
    "$@"
  fi
}

run_with_timeout() {
  local secs="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout -k 5 "$secs" "$@"
  else
    python3 - "$secs" "$@" <<'PY'
import subprocess, sys
secs = float(sys.argv[1])
cmd = sys.argv[2:]
proc = subprocess.Popen(cmd)
try:
    sys.exit(proc.wait(timeout=secs))
except subprocess.TimeoutExpired:
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
    sys.exit(124)
PY
  fi
}

q4m_pkg_config_path() {
  if [[ "$UNAME_S" == Darwin ]]; then
    print -r -- "$Q4M_DEPS/lib/pkgconfig:$Q4M_DEPS/openal-soft/lib/pkgconfig"
  else
    print -r -- "$Q4M_DEPS/lib/pkgconfig"
  fi
}

run_meson() {
  if [[ -n "${Q4M_MESON:-}" ]]; then
    run_throttled ${=Q4M_MESON} "$@"
  elif command -v meson >/dev/null 2>&1; then
    run_throttled meson "$@"
  elif command -v uvx >/dev/null 2>&1; then
    run_throttled uvx --from meson meson "$@"
  else
    die "meson not found (set Q4M_MESON, install meson, or install uvx)"
  fi
}

fetch_tarball() {
  local url="$1" dest="$2" expected_sha="$3"
  mkdir -p "${dest:h}"
  if [[ -f "$dest" ]]; then
    local got="$(sha256_of "$dest")"
    if [[ "$got" == "$expected_sha" ]]; then
      return 0
    fi
    say "checksum mismatch for ${dest:t} ($got != $expected_sha); re-downloading"
    rm -f "$dest"
  fi
  say "downloading ${dest:t}"
  curl -fL --retry 3 --retry-delay 2 -o "${dest}.tmp" "$url"
  local got="$(sha256_of "${dest}.tmp")"
  if [[ "$got" != "$expected_sha" ]]; then
    rm -f "${dest}.tmp"
    die "sha256 mismatch for ${dest:t}: got $got, expected $expected_sha"
  fi
  mv "${dest}.tmp" "$dest"
}

compute_overlay_stamp() {
  python3 - "$Q4M_PATCH_DIR" "$Q4M_OVERLAY_DIR" "$OPENQ4_COMMIT" <<'PY'
import hashlib, pathlib, sys
h = hashlib.sha256()
h.update(sys.argv[3].encode())
for root_arg in sys.argv[1:3]:
    root = pathlib.Path(root_arg)
    for p in sorted(root.rglob('*')):
        if p.is_file():
            h.update(str(p.relative_to(root)).encode())
            h.update(b'\0')
            h.update(p.read_bytes())
            h.update(b'\0')
print(h.hexdigest())
PY
}

compute_patch_stamp() {
  python3 - "$Q4M_PATCH_DIR" "$OPENQ4_COMMIT" <<'PY'
import hashlib, pathlib, sys
h = hashlib.sha256()
h.update(sys.argv[2].encode())
root = pathlib.Path(sys.argv[1])
for p in sorted(root.glob('*.patch')):
    if p.is_file():
        h.update(p.name.encode())
        h.update(b'\0')
        h.update(p.read_bytes())
        h.update(b'\0')
print(h.hexdigest())
PY
}

with_cache_lock() {
  local lock="$Q4M_CACHE_DIR/$1.lock"
  shift
  mkdir -p "$Q4M_CACHE_DIR"
  local start=$SECONDS
  until mkdir "$lock" 2>/dev/null; do
    (( SECONDS - start < 900 )) || die "timeout waiting for $lock"
    sleep 1
  done
  setopt localoptions localtraps
  trap "rmdir -- ${(q)lock}" EXIT
  trap 'exit 1' INT TERM HUP
  unsetopt errexit
  ( set -e; "$@" )
}

prepare_mirror() {
  local mirror="$1" ref="$2" stage
  if [[ ! -d "$mirror" ]]; then
    git init --quiet --bare "$mirror"
    git -C "$mirror" config uploadpack.allowFilter true
    git -C "$mirror" remote add origin "$OPENQ4_URL"
    git -C "$mirror" config remote.origin.promisor true
    git -C "$mirror" config remote.origin.partialclonefilter blob:none
  fi
  git -C "$mirror" show-ref --verify --quiet "$ref" && return 0
  if ! git -C "$mirror" show-ref --verify --quiet "refs/heads/pin-$OPENQ4_COMMIT"; then
    git -C "$mirror" fetch --depth=1 --no-tags origin "${OPENQ4_COMMIT}:refs/heads/pin-$OPENQ4_COMMIT"
  fi
  stage="$(mktemp -d "$Q4M_CACHE_DIR/patch-stage.XXXXXXXX")"
  trap 'exit 1' INT TERM HUP
  git -C "$mirror" worktree add --detach --no-checkout "$stage" "$OPENQ4_COMMIT"
  trap "if [[ -f ${(q)stage}/.git ]]; then git -C ${(q)mirror} worktree remove --force ${(q)stage}; fi" EXIT ZERR
  git -C "$stage" sparse-checkout set --no-cone "${Q4M_SPARSE_PATTERNS[@]}"
  git -C "$stage" reset --hard --quiet HEAD
  git -C "$stage" apply --index "${patches[@]}"
  run_throttled python3 "$stage/tools/ui/build_retained_screens.py"
  run_throttled python3 "$stage/tools/ui/build_remastered_hud.py" --only remastered_scoreboard.rui --only remastered_mp.rui --only hud_editor.rui --only remastered_marine.rui
  git -C "$stage" add -- "${Q4M_GENERATED_UI_FILES[@]}"
  local tree
  tree="$(git -C "$stage" write-tree --missing-ok)"
  git -C "$mirror" update-ref "$ref" "$tree"
}

enable_ccache() {
  if command -v ccache >/dev/null; then
    export CCACHE_DIR="$Q4M_CACHE_DIR/ccache" CCACHE_MAXSIZE="${Q4M_CCACHE_MAXSIZE:-10G}"
    export CCACHE_BASEDIR="${1:A}" CCACHE_NOHASHDIR=true
    export CCACHE_SLOPPINESS=pch_defines,time_macros,include_file_mtime,include_file_ctime
    export CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_CXX_COMPILER_LAUNCHER=ccache
  fi
}

cmd_fetch() {
  local mirror="$Q4M_CACHE_DIR/openq4.git"
  mkdir -p "$Q4M_WORK"
  local -a patches=("$Q4M_PATCH_DIR"/*.patch(N))
  (( $#patches > 0 )) || die "no patches found in $Q4M_PATCH_DIR"
  local patch_stamp
  patch_stamp="$(compute_patch_stamp)"
  local ref="refs/q4m/$patch_stamp"
  with_cache_lock mirror prepare_mirror "$mirror" "$ref"
  local -a check_paths=()
  if [[ ! -d "$Q4M_SRC/.git" ]]; then
    check_paths=(src/renderer/Metal)
    git clone --no-hardlinks --no-checkout --reference-if-able "$mirror" --depth=1 --filter=blob:none \
      -b "pin-$OPENQ4_COMMIT" "file://$mirror" "$Q4M_SRC"
  fi
  local alternates="$Q4M_SRC/.git/objects/info/alternates"
  grep -Fqx "$mirror/objects" "$alternates" 2>/dev/null || print -r -- "$mirror/objects" >> "$alternates"
  local sparse="$Q4M_SRC/.git/info/sparse-checkout"
  if [[ "$(cat "$sparse" 2>/dev/null || true)" != "${(F)Q4M_SPARSE_PATTERNS}" ||
        "$(git -C "$Q4M_SRC" config --bool core.sparseCheckout || true)" != true ]]; then
    git -C "$Q4M_SRC" sparse-checkout set --no-cone "${Q4M_SPARSE_PATTERNS[@]}"
  fi
  local tree head_sha
  tree="$(git -C "$mirror" rev-parse "$ref")"
  git -C "$Q4M_SRC" update-ref --no-deref HEAD "$OPENQ4_COMMIT"
  GIT_NO_LAZY_FETCH=1 git -C "$Q4M_SRC" -c checkout.workers="$Q4M_JOBS" read-tree --reset -u "$tree"
  head_sha="$(git -C "$Q4M_SRC" rev-parse HEAD)"
  [[ "$head_sha" == "$OPENQ4_COMMIT" ]] || die "HEAD mismatch: got $head_sha, expected $OPENQ4_COMMIT"
  print -r -- "$patch_stamp" > "$Q4M_SRC/.q4m-patch-stamp"

  mkdir -p "$Q4M_SRC/src/renderer/Metal"
  rsync -rc --delete --exclude '.q4m-overlay-stamp' "$Q4M_OVERLAY_DIR/" "$Q4M_SRC/src/renderer/Metal/"
  local stamp
  stamp="$(compute_overlay_stamp)"
  print -r -- "$stamp" > "$Q4M_SRC/src/renderer/Metal/.q4m-overlay-stamp"

  local -a changed=()
  changed=(${(f)"$(GIT_NO_LAZY_FETCH=1 git -C "$Q4M_SRC" diff --cached --name-only)"})
  local -a unstaged=()
  unstaged=(${(f)"$(GIT_NO_LAZY_FETCH=1 git -C "$Q4M_SRC" diff --name-only -- "${check_paths[@]}")"})
  (( $#unstaged == 0 )) || die "unexpected unstaged upstream diffs: $unstaged"

  local f allowed
  for f in "${changed[@]}"; do
    [[ -n "$f" ]] || continue
    if (( ${Q4M_PATCH_ALLOWLIST[(Ie)$f]} == 0 && ${Q4M_GENERATED_UI_FILES[(Ie)$f]} == 0 )); then
      die "upstream file outside patch allowlist: $f"
    fi
  done

  local content_mb
  content_mb="$(du -sm "$Q4M_SRC/content" | awk '{print $1}')"
  say "fetch ok: HEAD=$head_sha content=${content_mb}MB patches=${#patches} stamp=${stamp[1,12]}"
  (( content_mb <= 400 )) || die "sparse content exceeds 400 MB (${content_mb} MB)"
}

cmd_deps() {
  [[ -d "$Q4M_SRC/.git" ]] || die "missing $Q4M_SRC: run scripts/q4-metal.zsh fetch first"

  enable_ccache "$Q4M_DEPS_BUILD"
  with_cache_lock deps build_deps
}

build_deps() {
  local expected_stamp="$Q4M_DEPS_STAMP"
  mkdir -p "$Q4M_DEPS_TARBALLS" "$Q4M_DEPS_BUILD" "$Q4M_DEPS"

  if [[ "$(cat "$Q4M_DEPS/.stamp" 2>/dev/null || true)" != "$expected_stamp" ]]; then
    local sdl_tgz="$Q4M_DEPS_TARBALLS/SDL3-${SDL3_VER}.tar.gz"
    fetch_tarball "$SDL3_URL" "$sdl_tgz" "$SDL3_SHA256"

    local sdl_src="$Q4M_DEPS_BUILD/SDL3-${SDL3_VER}"
    local sdl_bld="$Q4M_DEPS_BUILD/sdl3-build"
    rm -rf "$sdl_src" "$sdl_bld"
    tar -xzf "$sdl_tgz" -C "$Q4M_DEPS_BUILD"

    if [[ "$UNAME_S" == Linux ]]; then
      local oal_tgz="$Q4M_DEPS_TARBALLS/openal-soft-${OPENAL_VER}.tar.gz"
      fetch_tarball "$OPENAL_URL" "$oal_tgz" "$OPENAL_SHA256"

      say "building GL-free SDL3 ${SDL3_VER} into $Q4M_DEPS"
      run_throttled cmake -S "$sdl_src" -B "$sdl_bld" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$Q4M_DEPS" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DSDL_SHARED=ON \
        -DSDL_STATIC=OFF \
        -DSDL_OPENGL=OFF \
        -DSDL_OPENGLES=OFF \
        -DSDL_VULKAN=OFF \
        -DSDL_METAL=OFF \
        -DSDL_X11=OFF \
        -DSDL_WAYLAND=OFF \
        -DSDL_KMSDRM=OFF \
        -DSDL_UNIX_CONSOLE_BUILD=ON \
        -DSDL_PIPEWIRE=OFF \
        -DSDL_PULSEAUDIO=OFF \
        -DSDL_ALSA=OFF \
        -DSDL_JACK=OFF \
        -DSDL_SNDIO=OFF \
        -DSDL_TESTS=OFF \
        -DSDL_EXAMPLES=OFF
      run_throttled ninja -C "$sdl_bld" -j "$Q4M_JOBS" install
      mkdir -p "$Q4M_DEPS/share/q4m" "$Q4M_DEPS/share/licenses/SDL3"
      cp "$sdl_bld/include-config-release/build_config/SDL_build_config.h" "$Q4M_DEPS/share/q4m/SDL_build_config.h"
      [[ -f "$sdl_src/LICENSE.txt" ]] && cp "$sdl_src/LICENSE.txt" "$Q4M_DEPS/share/licenses/SDL3/LICENSE.txt"

      local oal_src="$Q4M_DEPS_BUILD/openal-soft-${OPENAL_VER}"
      local oal_bld="$Q4M_DEPS_BUILD/openal-build"
      rm -rf "$oal_src" "$oal_bld"
      tar -xzf "$oal_tgz" -C "$Q4M_DEPS_BUILD"
      sed -i 's/-Werror=undef/-Wno-error=undef/g' "$oal_src/CMakeLists.txt"

      say "building headless OpenAL Soft ${OPENAL_VER} into $Q4M_DEPS"
      run_throttled cmake -S "$oal_src" -B "$oal_bld" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$Q4M_DEPS" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_CXX_SCAN_FOR_MODULES=OFF \
        -DCMAKE_CXX_MODULE_STD=OFF \
        -DALSOFT_ENABLE_MODULES=OFF \
        -DALSOFT_WERROR=OFF \
        -DALSOFT_UTILS=OFF \
        -DALSOFT_EXAMPLES=OFF \
        -DALSOFT_BACKEND_ALSA=OFF \
        -DALSOFT_BACKEND_OSS=OFF \
        -DALSOFT_BACKEND_SOLARIS=OFF \
        -DALSOFT_BACKEND_SNDIO=OFF \
        -DALSOFT_BACKEND_QSA=OFF \
        -DALSOFT_BACKEND_WASAPI=OFF \
        -DALSOFT_BACKEND_DSOUND=OFF \
        -DALSOFT_BACKEND_WINMM=OFF \
        -DALSOFT_BACKEND_PORTAUDIO=OFF \
        -DALSOFT_BACKEND_PULSEAUDIO=OFF \
        -DALSOFT_BACKEND_PIPEWIRE=OFF \
        -DALSOFT_BACKEND_COREAUDIO=OFF \
        -DALSOFT_BACKEND_OPENSL=OFF \
        -DALSOFT_BACKEND_OBOE=OFF \
        -DALSOFT_BACKEND_SDL2=OFF \
        -DALSOFT_BACKEND_SDL3=OFF \
        -DALSOFT_BACKEND_JACK=OFF \
        -DALSOFT_BACKEND_OTHERIO=OFF \
        -DALSOFT_BACKEND_WAVE=ON
      run_throttled ninja -C "$oal_bld" -j "$Q4M_JOBS" install
    else
      say "building Metal-only arm64 SDL3 ${SDL3_VER} into $Q4M_DEPS"
      cmake -S "$sdl_src" -B "$sdl_bld" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$Q4M_DEPS" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
        -DSDL_SHARED=ON \
        -DSDL_STATIC=OFF \
        -DSDL_OPENGL=OFF \
        -DSDL_OPENGLES=OFF \
        -DSDL_VULKAN=OFF \
        -DSDL_METAL=ON \
        -DSDL_TESTS=OFF \
        -DSDL_EXAMPLES=OFF
      ninja -C "$sdl_bld" -j "$Q4M_JOBS" install
      mkdir -p "$Q4M_DEPS/share/q4m" "$Q4M_DEPS/share/licenses/SDL3"
      cp "$sdl_bld/include-config-release/build_config/SDL_build_config.h" "$Q4M_DEPS/share/q4m/SDL_build_config.h"
      [[ -f "$sdl_src/LICENSE.txt" ]] && cp "$sdl_src/LICENSE.txt" "$Q4M_DEPS/share/licenses/SDL3/LICENSE.txt"

      local sdl_dylib="$Q4M_DEPS/lib/libSDL3.0.dylib"
      [[ -f "$sdl_dylib" ]] || die "missing $sdl_dylib after SDL3 install"
      install_name_tool -id "@rpath/libSDL3.0.dylib" "$sdl_dylib"
      codesign --force --sign - "$sdl_dylib"

      local oal_root="$Q4M_DEPS/openal-soft"
      local oal_cxx="$Q4M_DEPS_BUILD/openal-cxx-wrapper.sh"
      rm -rf "$oal_root"
      cat > "$oal_cxx" <<'SH'
#!/bin/sh
exec /usr/bin/c++ "$@" -Wno-error=function-effects
SH
      chmod +x "$oal_cxx"
      say "preparing macOS OpenAL Soft ${OPENAL_VER} via upstream script into $oal_root"
      CXX="$oal_cxx" bash "$Q4M_SRC/tools/build/prepare_macos_openal_soft.sh" \
        --architecture "$Q4M_ARCH_TAG" \
        --deployment-target "$MACOSX_DEPLOYMENT_TARGET" \
        --output-root "$oal_root"
    fi

    print -r -- "$expected_stamp" > "$Q4M_DEPS/.stamp"
  else
    say "deps already built ($Q4M_DEPS/.stamp matches)"
  fi

  local sdl_cfg="$Q4M_DEPS/share/q4m/SDL_build_config.h"
  if [[ ! -f "$sdl_cfg" && -f "$Q4M_DEPS_BUILD/sdl3-build/include-config-release/build_config/SDL_build_config.h" ]]; then
    mkdir -p "$Q4M_DEPS/share/q4m"
    cp "$Q4M_DEPS_BUILD/sdl3-build/include-config-release/build_config/SDL_build_config.h" "$sdl_cfg"
  fi
  [[ -f "$sdl_cfg" ]] || die "missing $sdl_cfg after SDL3 install"
  if grep -Eq '^[[:space:]]*#define[[:space:]]+(SDL_VIDEO_OPENGL|SDL_VIDEO_VULKAN|SDL_VIDEO_DRIVER_X11)\b' "$sdl_cfg"; then
    die "SDL_build_config.h unexpectedly enabled GL, Vulkan, or X11"
  fi
  if [[ "$UNAME_S" == Darwin ]]; then
    grep -Eq '^[[:space:]]*#define[[:space:]]+SDL_VIDEO_METAL\b' "$sdl_cfg" \
      || die "SDL_build_config.h missing SDL_VIDEO_METAL on Darwin"
    say "verified $sdl_cfg: SDL_VIDEO_METAL=1, 0 SDL_VIDEO_OPENGL / SDL_VIDEO_VULKAN"
  else
    say "verified $sdl_cfg: 0 SDL_VIDEO_OPENGL / SDL_VIDEO_VULKAN / SDL_VIDEO_DRIVER_X11"
  fi

  say "caching required Meson subproject wraps"
  (
    cd "$Q4M_SRC"
    MESON_PACKAGE_CACHE_DIR="$Q4M_DEPS_TARBALLS" GIT_NO_LAZY_FETCH=1 run_meson subprojects download rmlui jsoncpp libtess2 zlib-ng
  )
  local link="$Q4M_WORK/deps/$Q4M_PLATFORM"
  if [[ "${Q4M_DEPS:A}" != "${link:A}" && ( ! -e "$link" || -L "$link" ) ]]; then
    ln -sfn "${Q4M_DEPS:A}" "$link"
  fi
  say "deps ok"
}

darwin_normalize_rpaths() {
  local bin="$1" want_rpaths="$2"
  local existing rp
  existing=(${(f)"$(otool -l "$bin" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')"})
  local modified=0
  for rp in "${existing[@]}"; do
    [[ -n "$rp" ]] || continue
    if [[ "$rp" != "@loader_path" && "$rp" != "@executable_path/../Frameworks" ]]; then
      install_name_tool -delete_rpath "$rp" "$bin"
      modified=1
    fi
  done
  if [[ "$want_rpaths" == "client" ]]; then
    existing=(${(f)"$(otool -l "$bin" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')"})
    if (( ${existing[(Ie)@loader_path]} == 0 )); then
      install_name_tool -add_rpath "@loader_path" "$bin"
      modified=1
    fi
    if (( ${existing[(Ie)@executable_path/../Frameworks]} == 0 )); then
      install_name_tool -add_rpath "@executable_path/../Frameworks" "$bin"
      modified=1
    fi
  fi
  if (( modified )); then
    codesign --force --sign - "$bin"
  fi
}

prepare_pure_compat_paks() {
  local cache_dir="$Q4M_CACHE_DIR/pure-compat"
  mkdir -p "$cache_dir"

  local pak015="$cache_dir/pak0-0.15.0.pk4"
  if [[ ! -f "$pak015" || "$(sha256_of "$pak015")" != "$OPENQ4_015_PAK0_SHA256" ]]; then
    local tgz="$Q4M_DEPS_TARBALLS/openq4-0.15.0-linux-x64-update.tar.xz"
    fetch_tarball "$OPENQ4_015_UPDATE_URL" "$tgz" "$OPENQ4_015_UPDATE_SHA256"
    say "extracting stock openQ4 0.15.0 baseoq4/pak0.pk4"
    python3 - "$tgz" "${pak015}.tmp" <<'PY'
import pathlib, shutil, sys, tarfile
tgz, out = sys.argv[1], pathlib.Path(sys.argv[2])
with tarfile.open(tgz, "r:xz") as tf:
    member = next((m for m in tf.getmembers() if m.name.lstrip("./") == "baseoq4/pak0.pk4"), None)
    if member is None:
        raise SystemExit("baseoq4/pak0.pk4 missing from v0.15.0 update archive")
    src = tf.extractfile(member)
    if src is None:
        raise SystemExit("could not read baseoq4/pak0.pk4 from v0.15.0 update archive")
    with out.open("wb") as dst:
        shutil.copyfileobj(src, dst)
PY
    local got="$(sha256_of "${pak015}.tmp")"
    if [[ "$got" != "$OPENQ4_015_PAK0_SHA256" ]]; then
      rm -f "${pak015}.tmp"
      die "sha256 mismatch for stock 0.15.0 pak0.pk4: got $got, expected $OPENQ4_015_PAK0_SHA256"
    fi
    mv "${pak015}.tmp" "$pak015"
  fi

  local pak016="$cache_dir/pak0-0.16.0-stock-${OPENQ4_COMMIT[1,12]}.pk4"
  if [[ ! -f "$pak016" ]]; then
    say "building stock openQ4 0.16.0 (${OPENQ4_COMMIT[1,12]}) pure-compat pak0.pk4"
    local tmp_dir="$(mktemp -d "$cache_dir/stock16.XXXXXXXX")"
    (
      trap "rm -rf ${(q)tmp_dir}" EXIT
      mkdir -p "$tmp_dir/content/baseoq4/pak0"
      GIT_NO_LAZY_FETCH=1 git -C "$Q4M_SRC" archive "${OPENQ4_COMMIT}:content/baseoq4/pak0" | tar -xf - -C "$tmp_dir/content/baseoq4/pak0"
      python3 "$Q4M_SRC/tools/build/build_openq4_pack.py" \
        --pak-name pak0.pk4 \
        --source-dir "$tmp_dir/content/baseoq4/pak0" \
        --out "${pak016}.tmp" \
        --source-root "$Q4M_SRC" >/dev/null
      mv "${pak016}.tmp" "$pak016"
    )
  fi
}

stage_pure_compat_paks() {
  local dest_dir="$1"
  with_cache_lock pure-compat prepare_pure_compat_paks
  mkdir -p "$dest_dir"
  rsync -cL "$Q4M_CACHE_DIR/pure-compat/pak0-0.15.0.pk4" "$dest_dir/pak0-0.15.0.pk4"
  rsync -cL "$Q4M_CACHE_DIR/pure-compat/pak0-0.16.0-stock-${OPENQ4_COMMIT[1,12]}.pk4" "$dest_dir/pak0-0.16.0-stock.pk4"
}

cmd_build() {
  enable_ccache "$Q4M_SRC"
  local use_pch=true
  (( $+commands[ccache] )) && use_pch=false
  [[ -d "$Q4M_SRC/.git" ]] || die "missing $Q4M_SRC: run scripts/q4-metal.zsh fetch first"
  [[ -f "$Q4M_DEPS/.stamp" ]] || die "missing $Q4M_DEPS/.stamp: run scripts/q4-metal.zsh deps first"

  mkdir -p "$Q4M_SRC/src/renderer/Metal"
  rsync -rc --delete --exclude '.q4m-overlay-stamp' "$Q4M_OVERLAY_DIR/" "$Q4M_SRC/src/renderer/Metal/"
  compute_overlay_stamp > "$Q4M_SRC/src/renderer/Metal/.q4m-overlay-stamp"

  mkdir -p "$Q4M_BUILD"
  local -a meson_args=(
    --backend ninja
    --buildtype=release
    -Dbuild_renderer_mtl=true
    -Drenderer_mtl_only=true
    "-Dq4m_backend=${Q4M_BACKEND}"
    -Dbuild_renderer_vk=false
    -Dbuild_renderer_gl=false
    -Dbuild_renderer_gles=disabled
    -Dopenxr=disabled
    -Dplatform_backend=sdl3
    -Dbuild_native_tests=false
    -Dbuild_dedicated=false
    "-Duse_pch=$use_pch"
  )
  if [[ "$UNAME_S" == Darwin ]]; then
    meson_args+=(-Dmacos_openal_provider=system)
  fi
  local pkg_cfg
  pkg_cfg="$(q4m_pkg_config_path)"
  local cache_key="ccache=${commands[ccache]:-}${MACOSX_DEPLOYMENT_TARGET:+|macos=$MACOSX_DEPLOYMENT_TARGET}"
  local conf_key="${(j: :)meson_args}|bot-sources=5|pkg=${pkg_cfg}|$cache_key"
  local previous="$(cat "$Q4M_BUILD/.q4m-conf" 2>/dev/null || true)"

  if [[ ! -f "$Q4M_BUILD/build.ninja" || "$previous" != "$conf_key" ]]; then
    local -a setup_cmd=(setup)
    local coredata="$Q4M_BUILD/meson-private/coredata.dat"
    if [[ -f "$coredata" ]]; then
      if [[ "$previous" == *"|$cache_key" ]]; then
        setup_cmd+=(--reconfigure --clearcache)
      else
        rm -f "$coredata"
      fi
    fi
    say "configuring Meson in $Q4M_BUILD"
    PKG_CONFIG_PATH="$pkg_cfg" GIT_NO_LAZY_FETCH=1 \
      run_meson "${setup_cmd[@]}" "$Q4M_BUILD" "$Q4M_SRC" "${meson_args[@]}"
    print -r -- "$conf_key" > "$Q4M_BUILD/.q4m-conf"
  fi

  say "building targets with ninja -j $Q4M_JOBS"
  GIT_NO_LAZY_FETCH=1 run_throttled ninja -C "$Q4M_BUILD" -j "$Q4M_JOBS"

  local client="$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}"
  local game="$Q4M_BUILD/content/baseoq4/game_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  [[ -f "$game" ]] || game="$Q4M_BUILD/game_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  local mod="$Q4M_BUILD/src/renderer/Metal/renderer-mtl_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  [[ -f "$mod" ]] || mod="$Q4M_BUILD/renderer-mtl_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"

  [[ -x "$client" ]] || die "missing client binary: $client"
  [[ -f "$game" ]] || die "missing game module: $game"
  [[ -f "$mod" ]] || die "missing Metal renderer module: $mod"

  [[ "${mod:A}" == "${Q4M_BUILD:A}/renderer-mtl_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}" ]] \
    || ln -sfn "${mod:A}" "$Q4M_BUILD/renderer-mtl_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  [[ "${game:A}" == "${Q4M_BUILD:A}/game_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}" ]] \
    || ln -sfn "${game:A}" "$Q4M_BUILD/game_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  if [[ "$UNAME_S" == Darwin ]]; then
    local metallib="$Q4M_BUILD/src/renderer/Metal/shaders/q4mtl.metallib"
    [[ -f "$metallib" ]] || die "missing prebuilt metallib: $metallib"
    ln -sfn "${metallib:A}" "$Q4M_BUILD/q4mtl.metallib"
    ln -sfn "${Q4M_DEPS:A}/lib/libSDL3.0.dylib" "$Q4M_BUILD/libSDL3.0.dylib"
    ln -sfn "${Q4M_DEPS:A}/openal-soft/lib/libopenal.1.dylib" "$Q4M_BUILD/libopenal.1.dylib"
    darwin_normalize_rpaths "$client" client
    darwin_normalize_rpaths "${game:A}" module
    darwin_normalize_rpaths "${mod:A}" module
  fi
  local pk
  for pk in pak0.pk4 pak1.pk4 pak2.pk4 pak3.pk4 zpak_english_awakening.pk4; do
    [[ -f "$Q4M_BUILD/baseoq4/$pk" ]] || die "missing content pack: $Q4M_BUILD/baseoq4/$pk"
  done
  stage_pure_compat_paks "$Q4M_BUILD/baseoq4/pure-compat"

  say "build ok: client=${client:t} game=${game:t} renderer=${mod:t} packs=5 pure-compat=2"
}

cmd_gen_gltypes() {
  local check_only=0
  if [[ "${1:-}" == "--check" ]]; then
    check_only=1
    shift
  fi
  (( $# == 0 )) || die "usage: scripts/q4-metal.zsh gen-gltypes [--check]"
  [[ -d "$Q4M_SRC/.git" ]] || die "missing $Q4M_SRC: run scripts/q4-metal.zsh fetch first"

  local glew_h="$Q4M_SRC/src/external/glew/glew.h"
  local gl_dir="${Q4M_GL_HEADER_DIR:-/usr/include/GL}"
  local out_file="$Q4M_OVERLAY_DIR/compat/q4m_gltypes.h"
  [[ -f "$glew_h" ]] || die "missing pinned GLEW header: $glew_h"
  [[ -f "$gl_dir/glcorearb.h" ]] || die "missing Khronos glcorearb.h in $gl_dir (set Q4M_GL_HEADER_DIR)"

  python3 - "$Q4M_SRC" "$glew_h" "$gl_dir" "$out_file" "$check_only" <<'PY'
import pathlib
import re
import subprocess
import sys

src = pathlib.Path(sys.argv[1])
glew_path = pathlib.Path(sys.argv[2])
gl_dir = pathlib.Path(sys.argv[3])
out_path = pathlib.Path(sys.argv[4])
check_only = int(sys.argv[5]) != 0

def emit(args):
    out = subprocess.check_output(
        [sys.executable, str(src / "tools/build/meson_sources.py")] + args,
        text=True,
    )
    return [line.strip() for line in out.splitlines() if line.strip()]

files = set()
for host in ("linux", "darwin"):
    files.update(emit([
        "--host-system", host,
        "--platform-backend", "sdl3",
        "--linux-x11-helpers", "false",
        "--include-game", "false",
        "--renderer", "module",
    ]))
files.update(emit(["--emit", "imagetools"]))
files.update(emit(["--emit", "render_geo"]))
files.update(emit(["--emit", "renderer_mtl"]))

for sub in ("src/game", "src/bse", "src/idlib"):
    for p in (src / sub).rglob("*"):
        if p.suffix in (".c", ".cpp", ".h", ".hpp", ".inl") and p.is_file():
            files.add(p.relative_to(src).as_posix())

excluded_prefixes = (
    "src/external/",
    "src/renderer/Vulkan/",
    "src/renderer/OpenGL/",
    "src/renderer/GLES/",
    "src/renderer/Metal/",
    "src/tools/",
    "src/sys/win32/",
    "src/sys/android/",
)
excluded_exact = {
    "src/renderer/glext.h",
    "src/renderer/wglext.h",
    "src/renderer/qgl_linked.h",
}
for p in (src / "src").rglob("*"):
    if p.suffix in (".h", ".hpp", ".inl") and p.is_file():
        rel = p.relative_to(src).as_posix()
        if rel in excluded_exact or any(rel.startswith(pref) for pref in excluded_prefixes):
            continue
        files.add(rel)

used_enums = set()
used_gl_ids = set()
used_glew_macros = set()

for rel in sorted(files):
    p = src / rel
    if not p.is_file():
        continue
    txt = p.read_text(encoding="utf-8", errors="ignore")
    txt = re.sub(r"//[^\n]*", "", txt)
    txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
    txt = re.sub(r'"(?:\\.|[^"\\])*"', '""', txt)
    used_enums.update(re.findall(r"\bGL_[A-Z0-9_]+\b", txt))
    used_gl_ids.update(re.findall(r"\bgl[A-Z][A-Za-z0-9_]*\b", txt))
    used_glew_macros.update(re.findall(r"\bGLEW_[A-Za-z0-9_]+\b", txt))

def parse_enum_defines(path):
    defs = {}
    if not path.is_file():
        return defs
    for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        m = re.match(r"^\s*#define\s+(GL_[A-Z0-9_]+)\s+((?:0x[0-9A-Fa-f]+|\d+)[uUlL]*)\b", line)
        if m:
            raw = m.group(2)
            val = int(raw.rstrip("uUlL"), 0)
            defs[m.group(1)] = (val, raw)
    return defs

glew_text = glew_path.read_text(encoding="utf-8", errors="ignore")
glew_enums = parse_enum_defines(glew_path)
khronos_headers = [
    ("glcorearb.h", parse_enum_defines(gl_dir / "glcorearb.h")),
    ("glext.h", parse_enum_defines(gl_dir / "glext.h")),
    ("gl.h", parse_enum_defines(gl_dir / "gl.h")),
]

KNOWN_BITMASK_EXCEPTIONS = {
    "GL_ALL_ATTRIB_BITS": (0x000FFFFF, 0xFFFFFFFF),
}

verified_enums = {}
counts = {"glcorearb.h": 0, "glext.h": 0, "gl.h": 0}
unverified = []
mismatches = []

for name in sorted(k for k in used_enums if k in glew_enums):
    gval, graw = glew_enums[name]
    matched_header = None
    for hname, hdefs in khronos_headers:
        if name not in hdefs:
            continue
        kval, _ = hdefs[name]
        if kval == gval:
            matched_header = hname
            break
        if name in KNOWN_BITMASK_EXCEPTIONS and KNOWN_BITMASK_EXCEPTIONS[name] == (gval, kval):
            matched_header = hname
            break
        mismatches.append((name, hex(gval), hname, hex(kval)))
        matched_header = hname
        break
    if matched_header is None:
        unverified.append(name)
    else:
        counts[matched_header] += 1
        verified_enums[name] = graw

if unverified:
    sys.stderr.write(f"[q4-metal] gen-gltypes: {len(unverified)} enums missing from Khronos headers: {unverified}\n")
    sys.exit(1)
if mismatches:
    sys.stderr.write(f"[q4-metal] gen-gltypes: enum value mismatches between GLEW and Khronos: {mismatches}\n")
    sys.exit(1)

gl11_protos = {}
for m in re.finditer(r"^\s*GLAPI\s+(.+?)\s+GLAPIENTRY\s+(gl[A-Z][A-Za-z0-9_]*)\s*\(([^;]*)\)\s*;", glew_text, re.M):
    ret = " ".join(m.group(1).split())
    fname = m.group(2)
    args = " ".join(m.group(3).split())
    gl11_protos[fname] = (ret, args)

ext_sym = {}
for m in re.finditer(r"^\s*#define\s+(gl[A-Z][A-Za-z0-9_]*)\s+GLEW_GET_FUN\((__glew[A-Za-z0-9_]+)\)", glew_text, re.M):
    ext_sym[m.group(1)] = m.group(2)

fun_type = {}
for m in re.finditer(r"^\s*GLEW_FUN_EXPORT\s+(PFNGL[A-Z0-9_]+PROC)\s+(__glew[A-Za-z0-9_]+)\s*;", glew_text, re.M):
    fun_type[m.group(2)] = m.group(1)

pfn_sig = {}
for m in re.finditer(r"^\s*typedef\s+(.+?)\s*\(\s*GLAPIENTRY\s*\*\s*(PFNGL[A-Z0-9_]+PROC)\s*\)\s*\(([^;]*)\)\s*;", glew_text, re.M):
    ret = " ".join(m.group(1).split())
    tname = m.group(2)
    args = " ".join(m.group(3).split())
    pfn_sig[tname] = (ret, args)

used_gl11 = sorted(k for k in used_gl_ids if k in gl11_protos)
used_ext = sorted(k for k in used_gl_ids if k in ext_sym)

for fname in used_ext:
    sym = ext_sym[fname]
    if sym not in fun_type or fun_type[sym] not in pfn_sig:
        sys.stderr.write(f"[q4-metal] gen-gltypes: missing PFNGL signature for {fname}\n")
        sys.exit(1)

glew_feature_flags = sorted(m for m in used_glew_macros if m != "GLEW_OK")

lines = [
    "// SPDX-License-Identifier: GPL-3.0-or-later",
    "// Copyright (C) 2026 ql-on-mac / q4-metal contributors",
    "//",
    "// Generated by: scripts/q4-metal.zsh gen-gltypes",
    "// Cross-checked against pinned openQ4 GLEW and Khronos OpenGL Registry",
    "// headers (glcorearb.h / glext.h / gl.h).",
    "//",
    "// OpenGL enum values and type definitions are derived from the Khronos",
    "// OpenGL Registry headers (Copyright (c) 2013-2020 The Khronos Group Inc.,",
    "// licensed under the MIT License / Apache-2.0).",
    "",
    "#ifndef __Q4M_GLTYPES_H__",
    "#define __Q4M_GLTYPES_H__",
    "",
    "#include <stddef.h>",
    "#include <stdint.h>",
    "",
    "#ifndef GLAPI",
    "#define GLAPI",
    "#endif",
    "#ifndef GLAPIENTRY",
    "#define GLAPIENTRY",
    "#endif",
    "#ifndef APIENTRY",
    "#define APIENTRY",
    "#endif",
    "",
    "typedef unsigned int GLenum;",
    "typedef unsigned int GLbitfield;",
    "typedef unsigned int GLuint;",
    "typedef int GLint;",
    "typedef int GLsizei;",
    "typedef unsigned char GLboolean;",
    "typedef signed char GLbyte;",
    "typedef short GLshort;",
    "typedef unsigned char GLubyte;",
    "typedef unsigned short GLushort;",
    "typedef unsigned long GLulong;",
    "typedef float GLfloat;",
    "typedef float GLclampf;",
    "typedef double GLdouble;",
    "typedef double GLclampd;",
    "typedef void GLvoid;",
    "typedef char GLchar;",
    "typedef char GLcharARB;",
    "typedef unsigned int GLhandleARB;",
    "typedef unsigned short GLhalf;",
    "typedef unsigned short GLhalfNV;",
    "typedef ptrdiff_t GLintptr;",
    "typedef ptrdiff_t GLsizeiptr;",
    "typedef ptrdiff_t GLintptrARB;",
    "typedef ptrdiff_t GLsizeiptrARB;",
    "typedef int64_t GLint64EXT;",
    "typedef uint64_t GLuint64EXT;",
    "typedef GLint64EXT GLint64;",
    "typedef GLuint64EXT GLuint64;",
    "struct __GLsync;",
    "typedef struct __GLsync *GLsync;",
    "",
    "#ifdef __cplusplus",
    'static_assert( sizeof( GLenum ) == 4, "GLenum ABI size mismatch" );',
    'static_assert( sizeof( GLbitfield ) == 4, "GLbitfield ABI size mismatch" );',
    'static_assert( sizeof( GLuint ) == 4, "GLuint ABI size mismatch" );',
    'static_assert( sizeof( GLint ) == 4, "GLint ABI size mismatch" );',
    'static_assert( sizeof( GLsizei ) == 4, "GLsizei ABI size mismatch" );',
    'static_assert( sizeof( GLboolean ) == 1, "GLboolean ABI size mismatch" );',
    'static_assert( sizeof( GLbyte ) == 1, "GLbyte ABI size mismatch" );',
    'static_assert( sizeof( GLshort ) == 2, "GLshort ABI size mismatch" );',
    'static_assert( sizeof( GLubyte ) == 1, "GLubyte ABI size mismatch" );',
    'static_assert( sizeof( GLushort ) == 2, "GLushort ABI size mismatch" );',
    'static_assert( sizeof( GLfloat ) == 4, "GLfloat ABI size mismatch" );',
    'static_assert( sizeof( GLclampf ) == 4, "GLclampf ABI size mismatch" );',
    'static_assert( sizeof( GLdouble ) == 8, "GLdouble ABI size mismatch" );',
    'static_assert( sizeof( GLclampd ) == 8, "GLclampd ABI size mismatch" );',
    'static_assert( sizeof( GLhandleARB ) == 4, "GLhandleARB ABI size mismatch" );',
    'static_assert( sizeof( GLhalf ) == 2, "GLhalf ABI size mismatch" );',
    'static_assert( sizeof( GLintptr ) == sizeof( ptrdiff_t ), "GLintptr ABI size mismatch" );',
    'static_assert( sizeof( GLsizeiptr ) == sizeof( ptrdiff_t ), "GLsizeiptr ABI size mismatch" );',
    'static_assert( sizeof( GLint64 ) == 8, "GLint64 ABI size mismatch" );',
    'static_assert( sizeof( GLuint64 ) == 8, "GLuint64 ABI size mismatch" );',
    'static_assert( sizeof( GLsync ) == sizeof( void * ), "GLsync ABI size mismatch" );',
    "#endif",
    "",
]

for name, raw in verified_enums.items():
    lines.append(f"#define {name} {raw}")

lines += [
    "",
    "#define GLEW_OK 0",
]
for flag in glew_feature_flags:
    lines.append(f"#define {flag} 0")

lines += [
    "#ifdef __cplusplus",
    "inline GLboolean q4m_glewExperimental = 0;",
    "static inline GLenum q4m_glewInit( void ) { return GLEW_OK; }",
    'static inline const GLubyte *q4m_glewGetErrorString( GLenum ) { return (const GLubyte *)""; }',
    "#else",
    "static GLboolean q4m_glewExperimental = 0;",
    "static inline GLenum q4m_glewInit( void ) { return GLEW_OK; }",
    'static inline const GLubyte *q4m_glewGetErrorString( GLenum err ) { (void)err; return (const GLubyte *)""; }',
    "#endif",
    "#define glewExperimental q4m_glewExperimental",
    "#define glewInit q4m_glewInit",
    "#define glewGetErrorString q4m_glewGetErrorString",
    "",
    "#ifdef __cplusplus",
    'extern "C" {',
    "#endif",
]

for fname in used_gl11:
    ret, args = gl11_protos[fname]
    lines.append(f"{ret} q4m_{fname}({args});")

lines += [
    "#ifdef __cplusplus",
    "}",
    "#endif",
    "",
]

for fname in used_gl11:
    lines.append(f"#define {fname} q4m_{fname}")

lines += [
    "",
]

emitted_pfns = set()
for fname in used_ext:
    tname = fun_type[ext_sym[fname]]
    if tname not in emitted_pfns:
        ret, args = pfn_sig[tname]
        lines.append(f"typedef {ret} (GLAPIENTRY * {tname})({args});")
        emitted_pfns.add(tname)

lines += [
    "#ifdef __cplusplus",
]
for fname in used_ext:
    tname = fun_type[ext_sym[fname]]
    lines.append(f"inline constexpr {tname} q4m_{fname} = nullptr;")
lines += [
    "#else",
]
for fname in used_ext:
    tname = fun_type[ext_sym[fname]]
    lines.append(f"static {tname} const q4m_{fname} = NULL;")
lines += [
    "#endif",
    "",
]
for fname in used_ext:
    lines.append(f"#define {fname} q4m_{fname}")

lines += [
    "",
    "#endif",
    "",
]

content = "\n".join(lines)
if check_only:
    if not out_path.is_file() or out_path.read_text(encoding="utf-8") != content:
        sys.stderr.write(f"[q4-metal] gen-gltypes: {out_path} is out of date; run scripts/q4-metal.zsh gen-gltypes\n")
        sys.exit(1)
    print(
        f"[q4-metal] gen-gltypes --check ok: {len(verified_enums)} enums "
        f"(glcorearb.h={counts['glcorearb.h']} glext.h={counts['glext.h']} gl.h={counts['gl.h']}), "
        f"{len(used_gl11)} core fns, {len(used_ext)} ext ptrs"
    )
else:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(content, encoding="utf-8")
    print(
        f"[q4-metal] gen-gltypes ok: wrote {out_path} with {len(verified_enums)} enums "
        f"(glcorearb.h={counts['glcorearb.h']} glext.h={counts['glext.h']} gl.h={counts['gl.h']}), "
        f"{len(used_gl11)} core fns, {len(used_ext)} ext ptrs"
    )
PY
}

cmd_audit() {
  local client="$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}"
  local game="$Q4M_BUILD/game_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  local mod="$Q4M_BUILD/renderer-mtl_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  [[ -x "$client" && -f "$game" && -f "$mod" ]] || die "build outputs missing; run scripts/q4-metal.zsh build first"

  local fail=0 bin hits sym_count

  if [[ "$UNAME_S" == Linux ]]; then
    local bad_libs=0
    for bin in "$client" "$game" "$mod"; do
      hits="$(readelf -d "$bin" | grep -E 'NEEDED' | grep -E 'libGL|libOpenGL|libEGL|libGLX|libvulkan|libglmt' || true)"
      if [[ -n "$hits" ]]; then
        say "FAIL NEEDED in ${bin:t}: $hits"
        bad_libs=$(( bad_libs + 1 ))
        fail=1
      fi
    done
    say "audit[readelf -d NEEDED]: $bad_libs forbidden libraries"

    local bad_undef=0
    for bin in "$client" "$game" "$mod"; do
      sym_count="$(nm -D --undefined-only "$bin" | wc -l | tr -d ' ')"
      if (( sym_count == 0 )); then
        say "FAIL nm -D --undefined-only returned empty symbol table for ${bin:t}"
        fail=1
      fi
      hits="$(nm -D --undefined-only "$bin" | awk '{print $NF}' | grep -E '^(SDL_GL_|SDL_Vulkan_|gl[A-Z]|glX|CGL|NSOpenGL|vk[A-Z]|VK_|_vk|_VK|Vk|glmt_)' || true)"
      if [[ -n "$hits" ]]; then
        say "FAIL undefined symbols in ${bin:t}:"
        print -r -- "$hits" | head -n 20
        bad_undef=$(( bad_undef + $(print -r -- "$hits" | wc -l) ))
        fail=1
      fi
    done
    say "audit[nm -D --undefined-only]: $bad_undef forbidden symbols"

    local exports
    exports="$(nm -D --defined-only "$mod" | awk '$2 ~ /^[TDBRWV]$/ {print $3}' | sort)"
    local expected_exports=$'GetRenderAPI\nopenQ4_Mem_GetModuleStats'
    if [[ "$exports" != "$expected_exports" ]]; then
      say "FAIL exports on ${mod:t}:"
      print -r -- "$exports"
      fail=1
    else
      say "audit[exports]: exactly GetRenderAPI + openQ4_Mem_GetModuleStats"
    fi

    local bad_def=0
    for bin in "$client" "$game" "$mod"; do
      sym_count="$(nm --defined-only "$bin" 2>/dev/null | wc -l | tr -d ' ')"
      if (( sym_count == 0 )); then
        say "FAIL nm --defined-only returned empty symbol table for ${bin:t} (stripped binary?)"
        fail=1
      fi
      hits="$(
        {
          nm -C --defined-only "$bin" 2>/dev/null | awk '$2 ~ /^[TtWw]$/ && $3 != "" {print $2, $3}' | grep -E ' (^|::|_)?gl[A-Z]'
          nm -g --defined-only "$bin" 2>/dev/null | awk '$3 != "" {print $2, $3}' | grep -E ' (^|::|_)?gl[A-Z]'
          nm -C --defined-only "$bin" 2>/dev/null | awk '$3 != "" {print $2, $3}' | grep -E ' (^|::)(_?vk[A-Z]|_?Vk[A-Z])|(^| |::|_)VK_'
        } | sort -u || true
      )"
      if [[ -n "$hits" ]]; then
        say "FAIL defined GL/VK symbols in ${bin:t}:"
        print -r -- "$hits" | head -n 20
        bad_def=$(( bad_def + $(print -r -- "$hits" | wc -l) ))
        fail=1
      fi
    done
    local renamed_gl
    renamed_gl="$(nm --defined-only "$mod" 2>/dev/null | grep -cE ' q4m_gl[A-Z]' || true)"
    if (( renamed_gl == 0 )); then
      say "FAIL expected renamed q4m_gl* symbols in ${mod:t}, found 0"
      fail=1
    fi
    say "audit[nm --defined-only]: $bad_def forbidden GL/VK symbols (q4m_gl* renamed=$renamed_gl)"
  else
    local bad_libs=0 libs_out
    for bin in "$client" "$game" "$mod"; do
      libs_out="$(otool -L "$bin" | tail -n +2 | awk '{print $1}')"
      hits="$(print -r -- "$libs_out" | grep -iE 'OpenGL|libGL([^a-z]|$)|libEGL|libGLES|MoltenVK|libvulkan|libglmt|ANGLE' || true)"
      if [[ -n "$hits" ]]; then
        say "FAIL otool -L forbidden library in ${bin:t}: $hits"
        bad_libs=$(( bad_libs + 1 ))
        fail=1
      fi
      hits="$(print -r -- "$libs_out" | grep -vE '^(/usr/lib/|/System/Library/Frameworks/|@rpath/libSDL3|@rpath/libopenal|@loader_path/)' || true)"
      if [[ -n "$hits" ]]; then
        say "FAIL otool -L unexpected library in ${bin:t}: $hits"
        bad_libs=$(( bad_libs + 1 ))
        fail=1
      fi
    done
    otool -L "$mod" | grep '/System/Library/Frameworks/Metal.framework/' >/dev/null || { say "FAIL ${mod:t} missing Metal.framework"; fail=1; }
    otool -L "$mod" | grep '/System/Library/Frameworks/QuartzCore.framework/' >/dev/null || { say "FAIL ${mod:t} missing QuartzCore.framework"; fail=1; }
    otool -L "$client" | grep '@rpath/libSDL3' >/dev/null || { say "FAIL ${client:t} missing @rpath/libSDL3"; fail=1; }
    otool -L "$client" | grep '@rpath/libopenal' >/dev/null || { say "FAIL ${client:t} missing @rpath/libopenal"; fail=1; }
    say "audit[otool -L]: $bad_libs forbidden/unexpected libraries (Metal/QuartzCore/@rpath/libSDL3/@rpath/libopenal ok)"

    local bad_undef=0
    for bin in "$client" "$game" "$mod"; do
      sym_count="$(nm -u "$bin" | wc -l | tr -d ' ')"
      if (( sym_count == 0 )); then
        say "FAIL nm -u returned empty symbol table for ${bin:t}"
        fail=1
      fi
      hits="$(nm -u "$bin" | sed 's/^_//' | grep -E '^(SDL_GL_|SDL_Vulkan_|gl[A-Z]|glX|CGL|NSOpenGL|vk[A-Z]|VK_|Vk|glmt_)' || true)"
      if [[ -n "$hits" ]]; then
        say "FAIL undefined symbols in ${bin:t}:"
        print -r -- "$hits" | head -n 20
        bad_undef=$(( bad_undef + $(print -r -- "$hits" | wc -l) ))
        fail=1
      fi
    done
    say "audit[nm -u]: $bad_undef forbidden symbols"

    local exports
    exports="$(nm -gU "$mod" | awk '{print $NF}' | sort)"
    local expected_exports=$'_GetRenderAPI\n_openQ4_Mem_GetModuleStats'
    if [[ "$exports" != "$expected_exports" ]]; then
      say "FAIL nm -gU exports on ${mod:t}:"
      print -r -- "$exports"
      fail=1
    else
      say "audit[nm -gU]: exactly _GetRenderAPI + _openQ4_Mem_GetModuleStats"
    fi

    local bad_def=0
    for bin in "$client" "$game" "$mod"; do
      sym_count="$(nm -U "$bin" 2>/dev/null | wc -l | tr -d ' ')"
      if (( sym_count == 0 )); then
        say "FAIL nm -U returned empty symbol table for ${bin:t}"
        fail=1
      fi
      hits="$(
        {
          nm -m "$bin" 2>/dev/null | awk '/__TEXT,__text/ {print $NF}' | grep -E '^_gl[A-Z]'
          nm -U "$bin" 2>/dev/null | awk '$2 ~ /^[TtWw]$/ {print $3}' | c++filt | grep -E '^(_|::)?gl[A-Z]|(^|::)(_?vk[A-Z]|_?Vk[A-Z])|(^|::|_)VK_'
        } | sort -u || true
      )"
      if [[ -n "$hits" ]]; then
        say "FAIL defined GL/VK symbols in ${bin:t}:"
        print -r -- "$hits" | head -n 20
        bad_def=$(( bad_def + $(print -r -- "$hits" | wc -l) ))
        fail=1
      fi
    done
    local renamed_gl
    renamed_gl="$(nm -U "$mod" 2>/dev/null | grep -cE ' _q4m_gl[A-Z]' || true)"
    if (( renamed_gl == 0 )); then
      say "FAIL expected renamed _q4m_gl* symbols in ${mod:t}, found 0"
      fail=1
    fi
    say "audit[nm -m/-U]: $bad_def forbidden GL/VK symbols (_q4m_gl* renamed=$renamed_gl)"

    local bad_rpath=0 rp
    for bin in "$client" "$game" "$mod"; do
      for rp in ${(f)"$(otool -l "$bin" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')"}; do
        [[ -n "$rp" ]] || continue
        if [[ "$rp" != "@loader_path" && "$rp" != "@executable_path/../Frameworks" ]]; then
          say "FAIL unexpected LC_RPATH in ${bin:t}: $rp"
          bad_rpath=$(( bad_rpath + 1 ))
          fail=1
        fi
      done
    done
    say "audit[LC_RPATH]: $bad_rpath unexpected rpaths"
  fi

  local bad_rt=0
  for bin in "$client" "$game" "$mod"; do
    hits="$(strings "$bin" | grep -E 'newLibraryWithSource|MTLCompileOptions|newCommandQueueWithMaxCommandBufferCount' || true)"
    if [[ -n "$hits" ]]; then
      say "FAIL forbidden Metal API/runtime-compile strings in ${bin:t}:"
      print -r -- "$hits" | head -n 10
      bad_rt=$(( bad_rt + $(print -r -- "$hits" | wc -l) ))
      fail=1
    fi
  done
  say "audit[strings]: $bad_rt forbidden runtime-compile/capped-queue references"

  local deps_out bad_deps
  deps_out="$(ninja -C "$Q4M_BUILD" -t deps)"
  [[ -n "$deps_out" ]] || die "ninja -t deps returned empty output"
  bad_deps="$(print -r -- "$deps_out" | grep -E 'glew|GL/|glext|glcorearb|wglext|SDL_opengl|SDL_vulkan|vulkan/|volk|vk_mem_alloc|MoltenVK|OpenGL\.framework|/glmt' || true)"
  if [[ -n "$bad_deps" ]]; then
    say "FAIL forbidden headers in ninja -t deps:"
    print -r -- "$bad_deps" | head -n 20
    fail=1
  fi
  say "audit[ninja -t deps]: 0 forbidden headers (zero allowlist)"

  local sdl_cfg="$Q4M_DEPS/share/q4m/SDL_build_config.h"
  [[ -f "$sdl_cfg" ]] || die "missing $sdl_cfg"
  if grep -Eq '^[[:space:]]*#define[[:space:]]+(SDL_VIDEO_OPENGL|SDL_VIDEO_VULKAN|SDL_VIDEO_DRIVER_X11)\b' "$sdl_cfg"; then
    say "FAIL SDL_build_config.h has GL/Vulkan/X11 enabled"
    fail=1
  else
    say "audit[SDL_build_config.h]: 0 GL/Vulkan/X11 defines"
  fi

  local bad_tracked
  bad_tracked="$(git -C "$ROOT" ls-files -- '*.pk4' '*.vfp' '*.map' '*.proc' || true)"
  if [[ -n "$bad_tracked" ]]; then
    say "FAIL tracked asset files in repo:"
    print -r -- "$bad_tracked"
    fail=1
  else
    say "audit[git ls-files]: 0 pk4/vfp/map/proc"
  fi

  (( fail == 0 )) || die "audit failed"
  say "audit: 0 GL headers, 0 Vulkan headers, 0 GL/VK/glmt symbols, 0 runtime-compile calls"
}

cmd_shadercheck() {
  local extra_args=("$@")
  say "shadercheck: running static shader & manifest check"
  zsh "$ROOT/scripts/check-q4m-shaders.zsh" "${extra_args[@]}"

  if [[ "$UNAME_S" == Linux ]]; then
    local smoke_keys="$Q4M_LOGS/smoke-keylog.txt"
    if (( $#extra_args == 0 )) && [[ -f "$smoke_keys" ]]; then
      say "shadercheck: validating $smoke_keys against manifest"
      zsh "$ROOT/scripts/check-q4m-shaders.zsh" --keys-only "$smoke_keys"
    fi
    say "shadercheck ok (Linux static + manifest)"
    return 0
  fi

  local metallib="$Q4M_BUILD/q4mtl.metallib"
  [[ -f "$metallib" ]] || metallib="$Q4M_BUILD/src/renderer/Metal/shaders/q4mtl.metallib"
  [[ -f "$metallib" ]] || die "missing q4mtl.metallib: run scripts/q4-metal.zsh build first"

  mkdir -p "$Q4M_WORK/build"
  local var_obj="$Q4M_WORK/build/q4m_variants_check.o"
  local chk_obj="$Q4M_WORK/build/q4mshadercheck.o"
  local chk_bin="$Q4M_WORK/build/q4mshadercheck"

  say "shadercheck: compiling q4mshadercheck"
  clang++ -std=c++20 -O2 -Wall -Wextra -Werror \
    -I"$Q4M_OVERLAY_DIR" \
    -c "$Q4M_OVERLAY_DIR/q4m_variants.cpp" -o "$var_obj"
  clang -fobjc-arc -O2 -Wall -Wextra -Werror \
    -I"$Q4M_OVERLAY_DIR" \
    -c "$Q4M_OVERLAY_DIR/tools/q4mshadercheck.m" -o "$chk_obj"
  clang++ -fobjc-arc -O2 \
    "$chk_obj" "$var_obj" \
    -framework Metal -framework Foundation \
    -o "$chk_bin"

  local bad_rt
  bad_rt="$(strings "$chk_bin" | grep -E 'newLibraryWithSource|MTLCompileOptions' || true)"
  [[ -z "$bad_rt" ]] || die "shadercheck: forbidden runtime-compile strings in q4mshadercheck: $bad_rt"

  say "shadercheck: verifying $metallib"
  local out
  out="$("$chk_bin" "$metallib")"
  print -r -- "$out"
  grep -Eq '^q4mshadercheck: [1-9][0-9]* functions, [1-9][0-9]* pipelines, 0 failures$' <<<"$out" \
    || grep -qF 'no Metal device; verified MTLB header' <<<"$out" \
    || die "shadercheck: missing expected '0 failures' summary line with linked pipelines"
  say "shadercheck ok (macOS metallib + reflection + PSO linking)"
}

cmd_fixture() {
  mkdir -p "$Q4M_WORK/build" "$Q4M_FIXTURE"
  local tool_bin="$Q4M_WORK/build/q4mfixture"
  say "building q4mfixture"
  run_throttled c++ -std=c++17 -O2 -Wall -Wextra -Werror \
    -o "$tool_bin" "$Q4M_OVERLAY_DIR/tools/q4mfixture.cpp"
  "$tool_bin" "$Q4M_FIXTURE"
  [[ -s "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" ]] || die "fixture: missing zz_q4mfixture.pk4"
  say "fixture ok: $Q4M_FIXTURE"
}

run_headless_client() {
  local name="$1" api="$2" expect_ok="$3" cfg_name="$4" timeout_secs="$5" trace_file="${6:-}" keylog_file="${7:-}" extra_env="${8:-}" game_module="${9:-}"
  local save_dir="$Q4M_WORK/smoke-save/$name"
  local -a module_args=()
  [[ -z "$game_module" ]] || module_args=(+set com_nextGameModule "$game_module")
  local log_file="$Q4M_LOGS/${name}.log"
  rm -rf "$save_dir"
  mkdir -p "$save_dir" "$Q4M_LOGS"
  [[ -n "$trace_file" ]] && rm -f "$trace_file"
  [[ -n "$keylog_file" ]] && rm -f "$keylog_file"

  local client="$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}"
  local rc=0
  local -a run_env=(
    "SDL_VIDEODRIVER=dummy"
    "SDL_AUDIODRIVER=dummy"
    "CI=1"
    "Q4M_STATS=100"
  )
  if [[ "$UNAME_S" == Linux ]]; then
    run_env+=("LD_LIBRARY_PATH=$Q4M_DEPS/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}")
  else
    run_env+=("Q4M_OFFSCREEN=1")
  fi
  if [[ -n "$trace_file" ]]; then
    run_env+=("Q4M_FLIP_TRACE=$trace_file")
  fi
  if [[ -n "$keylog_file" ]]; then
    run_env+=("Q4M_KEYLOG=$keylog_file")
  fi
  if [[ -n "$extra_env" ]]; then
    run_env+=("$extra_env")
  fi

  (
    cd "$Q4M_BUILD"
    run_with_timeout "$timeout_secs" env "${run_env[@]}" "$client" \
        +set fs_basepath "$Q4M_FIXTURE" \
        +set fs_savepath "$save_dir" \
        +set fs_validateOfficialPaks 0 \
        +set g_allowAssetlessStartup 1 \
        +set in_tty 0 \
        +set r_renderApi "$api" \
        +set com_skipIntroVideos 1 \
        +set com_skipLogoVideos 1 \
        +set s_noSound 1 \
        "${module_args[@]}" \
        +exec "$cfg_name"
  ) >"$log_file" 2>&1 || rc=$?

  if [[ "$expect_ok" == "ok" ]]; then
    (( rc == 0 )) || {
      say "FAIL $name exited $rc (tail of $log_file):"
      tail -n 40 "$log_file"
      return 1
    }
  else
    (( rc != 0 )) || {
      say "FAIL $name unexpectedly exited 0 (tail of $log_file):"
      tail -n 40 "$log_file"
      return 1
    }
  fi
  return 0
}

q4m_check_stats() {
  local label=$1 lines=$2 line field
  shift 2
  for line in "${(@f)lines}"; do
    for field in "$@"; do
      [[ " $line " == *" $field=0 "* ]] || die "$label: expected $field=0 in $line"
    done
  done
}

cmd_smoke() {
  [[ -x "$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}" ]] || die "missing build; run scripts/q4-metal.zsh build first"
  [[ -f "$Q4M_FIXTURE/q4base/autoexec_q4m.cfg" && -f "$Q4M_FIXTURE/q4base/q4m_soak.cfg" && -f "$Q4M_FIXTURE/q4base/q4m_maps.cfg" && -f "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" && -f "$Q4M_FIXTURE/q4base/pak001.pk4" ]] || cmd_fixture

  local trace_file="$Q4M_LOGS/smoke-flip-trace.txt"
  local keylog_file="$Q4M_LOGS/smoke-keylog.txt"
  say "smoke: r_renderApi metal"
  run_headless_client smoke-metal metal ok autoexec_q4m.cfg 120 "$trace_file" "$keylog_file"
  local log="$Q4M_LOGS/smoke-metal.log"
  grep -Eq "Loading renderer module: api='metal' path='.*/renderer-mtl_${Q4M_ARCH_TAG}\.${Q4M_MOD_EXT}'" "$log" \
    || die "smoke[metal]: missing Loading renderer module line"
  grep -qF "Renderer API: metal (module)" "$log" \
    || die "smoke[metal]: missing 'Renderer API: metal (module)' line"
  if grep -qi "renderer API fallback" "$log"; then
    die "smoke[metal]: unexpected renderer API fallback line"
  fi

  if [[ "$Q4M_BACKEND" == null ]]; then
    local stats_lines stats_count last_views2d
    stats_lines="$(grep -E '^q4m-null: frames=' "$log" || true)"
    stats_count="$(print -r -- "$stats_lines" | grep -c '^q4m-null: frames=' || true)"
    (( stats_count >= 3 )) || die "smoke[metal]: expected >= 3 q4m-null stats lines, got $stats_count"
    q4m_check_stats "smoke[metal]" "$stats_lines" errors unknown_format upload_mismatch
    last_views2d="$(print -r -- "$stats_lines" | tail -n 1 | sed -E 's/.*views2d=([0-9]+).*/\1/')"
    (( last_views2d > 0 )) || die "smoke[metal]: expected views2d>0, got $last_views2d"
    say "smoke[metal] ok ($stats_count stats lines, views2d=$last_views2d, unknown_format=0, errors=0)"
    [[ -s "$keylog_file" ]] || die "smoke[metal]: empty keylog at $keylog_file"
    zsh "$ROOT/scripts/check-q4m-shaders.zsh" --keys-only "$keylog_file" \
      || die "smoke[metal]: keylog validation failed on $keylog_file"
    say "smoke[keylog] ok"
  else
    grep -Eq '^q4m: device=Apple M.* family=apple7\+ metal3 ' "$log" \
      || { tail -n 40 "$log"; die "smoke[metal]: missing expected 'q4m: device=Apple M... family=apple7+ metal3' line"; }
    local stats_lines stats_count
    stats_lines="$(grep -E '^q4m: stats frames=' "$log" || true)"
    stats_count="$(print -r -- "$stats_lines" | grep -c '^q4m: stats frames=' || true)"
    (( stats_count >= 3 )) || die "smoke[metal]: expected >= 3 q4m stats lines, got $stats_count"
    q4m_check_stats "smoke[metal]" "$stats_lines" pso_after_frame1
    grep -Eq '^q4m: shutdown .* pso_after_frame1=0 .* presenter_threads=0$' "$log" \
      || die "smoke[metal]: missing clean shutdown line with pso_after_frame1=0 and presenter_threads=0"
    say "smoke[metal] ok (Metal offscreen, $stats_count stats lines, pso_after_frame1=0, presenter_threads=0)"
  fi

  [[ -s "$trace_file" ]] || die "smoke[metal]: empty flip trace at $trace_file"
  python3 "$SHARED/applauncher/flipread.py" "$trace_file" --window 50 >/dev/null \
    || die "smoke[metal]: flipread.py failed on $trace_file"
  say "smoke[flipread --window 50] ok"

  say "smoke: r_renderApi best"
  run_headless_client smoke-best best ok autoexec_q4m.cfg 120
  log="$Q4M_LOGS/smoke-best.log"
  grep -Eq "Loading renderer module: api='metal' path='.*/renderer-mtl_${Q4M_ARCH_TAG}\.${Q4M_MOD_EXT}'" "$log" \
    || die "smoke[best]: did not load renderer-mtl_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}"
  grep -qF "Renderer API: metal (module)" "$log" \
    || die "smoke[best]: missing 'Renderer API: metal (module)'"
  say "smoke[best] ok"

  say "smoke: multiplayer map list"
  run_headless_client smoke-maps metal ok q4m_maps.cfg 120 "" "" "" game_mp
  log="$Q4M_LOGS/smoke-maps.log"
  grep -qF "Selected game module: logical='game_mp'" "$log" || die "smoke[maps]: the multiplayer game module did not start"
  grep -Eq 'mp/q4m_unflagged .* dm tourney duel( |$)' "$log" \
    || die "smoke[maps]: a map without game type flags is missing from the Duel list"
  grep -Eq 'mp/q4m_flagged .* ctf' "$log" || die "smoke[maps]: missing the flagged CTF map"
  if grep -Eq 'mp/q4m_flagged .* duel|(mp/q4m_hidden|game/q4m_campaign) .* duel' "$log"; then
    die "smoke[maps]: a map with explicit flags or a campaign map was offered for Duel"
  fi
  say "smoke[maps] ok (unflagged map offered for Duel, explicit flags kept)"

  say "smoke: r_renderApi gl (expect clean fatal)"
  run_headless_client smoke-gl gl fail autoexec_q4m.cfg 120
  log="$Q4M_LOGS/smoke-gl.log"
  grep -qF "OpenGL is not built in this package" "$log" \
    || { tail -n 30 "$log"; die "smoke[gl]: missing expected fatal message"; }
  if grep -rn 'seta r_renderApi "gl"' "$Q4M_WORK/smoke-save/smoke-gl" >/dev/null 2>&1; then
    die "smoke[gl]: config was rewritten to seta r_renderApi \"gl\""
  fi
  say "smoke[gl] ok (fatal message verified, no config rewrite)"
}

cmd_soak() {
  [[ -x "$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}" ]] || die "missing build; run scripts/q4-metal.zsh build first"
  [[ -f "$Q4M_FIXTURE/q4base/q4m_soak.cfg" && -f "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" && -f "$Q4M_FIXTURE/q4base/pak001.pk4" ]] || cmd_fixture

  local trace_file="$Q4M_LOGS/soak-flip-trace.txt"
  local keylog_file="$Q4M_LOGS/soak-keylog.txt"
  say "soak: 20x vid_restart (Q4M_FLIP_TRACE=$trace_file)"
  run_headless_client soak-metal metal ok q4m_soak.cfg 240 "$trace_file" "$keylog_file"
  local log="$Q4M_LOGS/soak-metal.log"

  if [[ "$Q4M_BACKEND" == null ]]; then
    local stats_lines
    stats_lines="$(grep -E '^q4m-null: frames=' "$log" || true)"
    [[ -n "$stats_lines" ]] || die "soak: no q4m-null stats lines found"
    q4m_check_stats "soak" "$stats_lines" errors unknown_format upload_mismatch prog_skip
    local last_restarts last_views3d last_shadows last_shadows_zfail last_interactions last_static_hits
    local last_fog last_blend last_soft last_materials last_post_scale last_gamma_tile
    local last_copy_color last_copy_depth last_subviews last_dp last_dm
    last_restarts="$(print -r -- "$stats_lines" | tail -n 1 | sed -E 's/.*restarts=([0-9]+).*/\1/')"
    (( last_restarts >= 20 )) || die "soak: expected >= 20 restarts, got $last_restarts"
    last_views3d="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^views3d=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_shadows="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^shadows=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_shadows_zfail="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^shadows_zfail=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_interactions="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^interactions=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_fog="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^fog=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_blend="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^blend=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_soft="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^soft_particles=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_materials="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^materials=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_post_scale="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^post_scale=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_gamma_tile="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^gamma_tile=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_copy_color="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^copy_color=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_copy_depth="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^copy_depth=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_subviews="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^subviews=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_dp="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^depth_persist=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_dm="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^depth_memless=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    last_static_hits="$(print -r -- "$stats_lines" | awk '{ for(i=1;i<=NF;i++) if($i~/^static_hits=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    (( last_views3d > 0 )) || die "soak: expected views3d>0 across 3D test scenes, got $last_views3d"
    (( last_shadows > 0 )) || die "soak: expected shadows>0 across 3D test scenes, got $last_shadows"
    (( last_shadows_zfail > 0 )) || die "soak: expected shadows_zfail>0 (Z-fail internal shadow volumes), got $last_shadows_zfail"
    (( last_interactions > 0 )) || die "soak: expected interactions>0 across 3D test scenes, got $last_interactions"
    (( last_fog > 0 )) || die "soak: expected fog>0 across 3D test scenes, got $last_fog"
    (( last_blend > 0 )) || die "soak: expected blend>0 across 3D test scenes, got $last_blend"
    (( last_soft > 0 )) || die "soak: expected soft_particles>0 across 3D test scenes, got $last_soft"
    (( last_materials > 0 )) || die "soak: expected materials>0 across material program scenes, got $last_materials"
    (( last_post_scale > 0 )) || die "soak: expected post_scale>0 across scaled scene exercise, got $last_post_scale"
    (( last_gamma_tile > 0 )) || die "soak: expected gamma_tile>0 across r_gamma sweep, got $last_gamma_tile"
    (( last_copy_color > 0 )) || die "soak: expected copy_color>0 across 3D test scenes, got $last_copy_color"
    (( last_copy_depth > 0 )) || die "soak: expected copy_depth>0 across 3D test scenes, got $last_copy_depth"
    (( last_subviews > 0 )) || die "soak: expected subviews>0 across 3D test scenes, got $last_subviews"
    (( last_dp > 0 )) || die "soak: expected depth_persist>0 across 3D test scenes, got $last_dp"
    (( last_dm > 0 )) || die "soak: expected depth_memless>0 across 3D test scenes, got $last_dm"
    (( last_static_hits > 0 )) || die "soak: expected static_hits>0 across 3D test scenes, got $last_static_hits"
    zsh "$ROOT/scripts/check-q4m-shaders.zsh" --keys-only "$keylog_file" \
      || die "soak: keylog validation failed on $keylog_file"
    say "soak[null] ok (restarts=$last_restarts, views3d=$last_views3d, shadows=$last_shadows, shadows_zfail=$last_shadows_zfail, interactions=$last_interactions, fog=$last_fog, blend=$last_blend, soft_particles=$last_soft, materials=$last_materials, post_scale=$last_post_scale, gamma_tile=$last_gamma_tile, prog_skip=0, copy_color=$last_copy_color, copy_depth=$last_copy_depth, subviews=$last_subviews, depth_persist=$last_dp, depth_memless=$last_dm, static_hits=$last_static_hits, unknown_format=0, errors=0)"
  else
    local shut_lines shut_count
    shut_lines="$(grep -E '^q4m: shutdown ' "$log" || true)"
    shut_count="$(print -r -- "$shut_lines" | grep -c '^q4m: shutdown ' || true)"
    (( shut_count >= 21 )) || die "soak: expected >= 21 shutdown lines (20 restarts + exit), got $shut_count"
    q4m_check_stats "soak" "$shut_lines" presenter_threads pso_after_frame1 prog_skip
    python3 - "$log" <<'PY'
import re, sys
text = open(sys.argv[1], errors="replace").read()
allocs = [int(m) for m in re.findall(r'^q4m: shutdown .* alloc_bytes=(\d+)', text, re.M)]
if len(allocs) < 21:
    sys.exit(f"expected >= 21 alloc samples, got {len(allocs)}")
base = allocs[1]
last = allocs[-1]
if base > 0:
    drift = abs(last - base) / float(base) * 100.0
else:
    drift = 0.0 if last == 0 else 100.0
print(f"[q4-metal] soak[metal] alloc_bytes baseline={base} final={last} drift={drift:.2f}%")
if drift > 5.0:
    sys.exit(f"allocation drift {drift:.2f}% exceeds 5.0% (baseline={base}, final={last})")
PY
    say "soak[metal] ok ($shut_count shutdowns, presenter_threads=0, pso_after_frame1=0, drift<=5%)"
  fi

  [[ -s "$trace_file" ]] || die "soak: empty flip trace at $trace_file"
  python3 "$SHARED/applauncher/flipread.py" "$trace_file" \
    || die "soak: flipread.py failed on $trace_file"
  say "soak[flipread] ok"

  cat > "$Q4M_FIXTURE/q4base/q4m_reload_soak.cfg" <<'CFG'
set com_residentGameModeSwitch 0
wait 20
set com_nextGameModule game_mp
reloadGameModule
wait 20
set com_nextGameModule game_sp
reloadGameModule
wait 20
set com_nextGameModule game_mp
reloadGameModule
wait 20
set com_nextGameModule game_sp
reloadGameModule
wait 20
quit
CFG
  local reload_env=""
  [[ "$UNAME_S" == Darwin ]] && reload_env="MTL_HUD_ENABLED=1"
  say "soak: 4x reloadGameModule preserved-window check${reload_env:+ ($reload_env)}"
  run_headless_client soak-reload metal ok q4m_reload_soak.cfg 180 "" "" "$reload_env"
  local reload_log="$Q4M_LOGS/soak-reload.log"
  local reused_count
  reused_count="$(grep -cF "SDL3: reusing preserved Metal window" "$reload_log" || true)"
  (( reused_count >= 4 )) || die "soak[reload]: expected >= 4 preserved Metal window reuses, got $reused_count"
  grep -qF "SDL3: graphics bridge: Metal" "$reload_log" \
    || die "soak[reload]: missing 'SDL3: graphics bridge: Metal' line"
  if [[ "$Q4M_BACKEND" == null ]]; then
    local reload_stats
    reload_stats="$(grep -E '^q4m-null: frames=' "$reload_log" || true)"
    [[ -n "$reload_stats" ]] || die "soak[reload]: no q4m-null stats lines found"
    q4m_check_stats "soak[reload]" "$reload_stats" errors prog_skip
  else
    local reload_shuts reload_shut_count
    reload_shuts="$(grep -E '^q4m: shutdown ' "$reload_log" || true)"
    reload_shut_count="$(print -r -- "$reload_shuts" | grep -c '^q4m: shutdown ' || true)"
    (( reload_shut_count >= 5 )) || die "soak[reload]: expected >= 5 shutdown lines, got $reload_shut_count"
    q4m_check_stats "soak[reload]" "$reload_shuts" presenter_threads pso_after_frame1 prog_skip
  fi
  say "soak[reload] ok (reused=$reused_count, bridge=Metal, prog_skip=0)"
}

cmd_focus_check() {
  [[ "$UNAME_S" == Darwin ]] || die "focus-check requires macOS"
  local client="$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}"
  [[ -x "$client" ]] || die "missing build; run scripts/q4-metal.zsh build first"

  local data_dir="${1:-}"
  local assetless=0
  if [[ -z "$data_dir" ]]; then
    local retail_dir="$Q4M_STORE/current"
    if [[ -f "$retail_dir/q4base/pak001.pk4" ]]; then
      data_dir="$retail_dir"
    else
      [[ -f "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" && -f "$Q4M_FIXTURE/q4base/pak001.pk4" ]] || cmd_fixture
      data_dir="$Q4M_FIXTURE"
      assetless=1
    fi
  fi

  local tmp_dir="$Q4M_WORK/focus-check"
  rm -rf "$tmp_dir"
  mkdir -p "$tmp_dir/home-focus" "$tmp_dir/home-reload/baseoq4" "$Q4M_LOGS"

  cat > "$tmp_dir/probe.mm" <<'OBJC'
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdint.h>
#include <unistd.h>

typedef uint64_t (*fn_get_flags)(void *);
typedef void *(*fn_get_win)(void);
typedef bool (*fn_get_size)(void *, int *, int *);

static int s_drawableSetCount = 0;
static void (*s_origSetDrawableSize)(id, SEL, CGSize) = NULL;
static void q4m_probeSetDrawableSize(id self, SEL _cmd, CGSize sz) {
    s_drawableSetCount++;
    s_origSetDrawableSize(self, _cmd, sz);
}

static void q4m_probeSendKey(NSWindow *kw, NSString *ch, unsigned short keyCode) {
    NSTimeInterval ts = [[NSProcessInfo processInfo] systemUptime];
    NSPoint pt = NSMakePoint(kw.frame.size.width * 0.5, kw.frame.size.height * 0.5);
    NSEvent *kd = [NSEvent keyEventWithType:NSEventTypeKeyDown location:pt modifierFlags:0 timestamp:ts windowNumber:kw.windowNumber context:nil characters:ch charactersIgnoringModifiers:ch isARepeat:NO keyCode:keyCode];
    NSEvent *ku = [NSEvent keyEventWithType:NSEventTypeKeyUp location:pt modifierFlags:0 timestamp:ts windowNumber:kw.windowNumber context:nil characters:ch charactersIgnoringModifiers:ch isARepeat:NO keyCode:keyCode];
    [NSApp sendEvent:kd];
    [NSApp sendEvent:ku];
}

__attribute__((constructor))
static void q4m_probeInit(void) {
    Method m = class_getInstanceMethod([CAMetalLayer class], @selector(setDrawableSize:));
    if (m) {
        s_origSetDrawableSize = (void (*)(id, SEL, CGSize))method_getImplementation(m);
        method_setImplementation(m, (IMP)q4m_probeSetDrawableSize);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        __block int tick = 0;
        [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
            tick++;
            NSWindow *kw = [NSApp keyWindow];
            fn_get_win getKbd = (fn_get_win)dlsym(RTLD_DEFAULT, "SDL_GetKeyboardFocus");
            fn_get_flags getFlags = (fn_get_flags)dlsym(RTLD_DEFAULT, "SDL_GetWindowFlags");
            fn_get_size getSize = (fn_get_size)dlsym(RTLD_DEFAULT, "SDL_GetWindowSize");
            fn_get_size getPix = (fn_get_size)dlsym(RTLD_DEFAULT, "SDL_GetWindowSizeInPixels");
            void *kf = getKbd ? getKbd() : NULL;
            uint64_t kflags = (kf && getFlags) ? getFlags(kf) : 0;
            int lw = 0, lh = 0, pw = 0, ph = 0;
            if (kf && getSize) getSize(kf, &lw, &lh);
            if (kf && getPix) getPix(kf, &pw, &ph);
            fprintf(stdout, "\nQ4M_FOCUS_TICK t=%d active=%d key=%d fs=%d inFoc=%d log=%dx%d pix=%dx%d setDrawableSize=%d win=%p\n",
                tick, [NSApp isActive] ? 1 : 0, kw ? (kw.isKeyWindow ? 1 : 0) : 0,
                kw ? ((kw.styleMask & NSWindowStyleMaskFullScreen) ? 1 : 0) : 0,
                (kflags & 0x200ull) ? 1 : 0, lw, lh, pw, ph, s_drawableSetCount, (__bridge void *)kw);
            fflush(stdout);
            const bool sendKeys = getenv("Q4M_PROBE_NO_KEYS") == NULL;
            if (sendKeys && tick == 6 && kw) {
                NSTimeInterval ts = [[NSProcessInfo processInfo] systemUptime];
                NSPoint p1 = NSMakePoint(kw.frame.size.width * 0.25, kw.frame.size.height * 0.45);
                NSPoint p2 = NSMakePoint(kw.frame.size.width * 0.50, kw.frame.size.height * 0.50);
                [NSApp sendEvent:[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:p1 modifierFlags:0 timestamp:ts windowNumber:kw.windowNumber context:nil eventNumber:1 clickCount:0 pressure:0]];
                [NSApp sendEvent:[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:p2 modifierFlags:0 timestamp:ts windowNumber:kw.windowNumber context:nil eventNumber:2 clickCount:0 pressure:0]];
                q4m_probeSendKey(kw, @"\xEF\x9C\x81", 125);
                q4m_probeSendKey(kw, @"`", 50);
                fprintf(stderr, "Q4M_FOCUS_INPUT_SENT t=%d\n", tick);
            }
            if (sendKeys && tick == 8 && kw) {
                q4m_probeSendKey(kw, @"q", 12);
                q4m_probeSendKey(kw, @"u", 32);
                q4m_probeSendKey(kw, @"i", 34);
                q4m_probeSendKey(kw, @"t", 17);
                q4m_probeSendKey(kw, @"\r", 36);
                fprintf(stderr, "Q4M_FOCUS_QUIT_TYPED t=%d\n", tick);
            }
            if (tick >= 40) [t invalidate];
        }];
    });
}
OBJC

  cat > "$tmp_dir/handover.mm" <<'SIM'
#import <Cocoa/Cocoa.h>
#include <unistd.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 480, 320)
            styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
            backing:NSBackingStoreBuffered defer:NO];
        [w makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
        execv(argv[1], &argv[1]);
        return 127;
    }
}
SIM

  clang++ -shared -fobjc-arc -framework Cocoa -framework QuartzCore "$tmp_dir/probe.mm" -o "$tmp_dir/probe.dylib"
  clang++ -fobjc-arc -framework Cocoa "$tmp_dir/handover.mm" -o "$tmp_dir/handover"

  local -a extra_args=()
  if (( assetless )); then
    extra_args+=(+set fs_validateOfficialPaks 0 +set g_allowAssetlessStartup 1)
  fi

  local focus_log="$Q4M_LOGS/focus-check.log"
  say "focus-check: FirstStart handover + fullscreen Space focus/input/HiDPI/console check"
  (
    cd "$Q4M_BUILD"
    run_with_timeout 25 env CI=1 SDL_VIDEO_MAC_FULLSCREEN_SPACES=1 MTL_HUD_ENABLED=1 \
      DYLD_INSERT_LIBRARIES="$tmp_dir/probe.dylib" \
      "$tmp_dir/handover" "$client" \
      +set fs_basepath "$data_dir" \
      +set fs_homepath "$tmp_dir/home-focus" \
      +set fs_savepath "$tmp_dir/home-focus" \
      +set r_renderApi metal \
      +set com_maxfps 240 \
      +set r_swapInterval 0 \
      +set r_fullscreen 1 \
      +set r_mode -2 \
      +set ui_retainedTrace 1 \
      "${extra_args[@]}"
  ) >"$focus_log" 2>&1 || die "focus-check: handover focus run failed (see $focus_log)"

  python3 - "$focus_log" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
ticks = [
    {k: int(v) for k, v in re.findall(r'([a-zA-Z]+)=(\d+)', line)}
    for line in text.splitlines()
    if line.startswith("Q4M_FOCUS_TICK ")
]
steady = [t for t in ticks if 4 <= t.get("t", 0) <= 8]
if len(steady) < 3:
    sys.exit(f"expected >= 3 steady focus ticks (t=4..8), got {len(steady)}")
for t in steady:
    if t.get("active") != 1 or t.get("key") != 1 or t.get("fs") != 1 or t.get("inFoc") != 1:
        sys.exit(f"lost focus/fullscreen at tick {t}")
drawable_counts = [t.get("setDrawableSize", -1) for t in steady]
if len(set(drawable_counts)) != 1:
    sys.exit(f"CAMetalLayer drawableSize thrashed during steady ticks: {drawable_counts}")
if "SDL3: graphics bridge: Metal" not in text:
    sys.exit("missing 'SDL3: graphics bridge: Metal'")
if "RETAINED_GUI_LOADED guis/console.rui" not in text:
    sys.exit("grave keypress did not open guis/console.rui")
if "Q4M_FOCUS_QUIT_TYPED" not in text:
    sys.exit("quit command was not typed into console")
if "com_videoRam=64 " in text or "com_performancePreset='minimum'" in text:
    sys.exit("unexpected fallback to com_videoRam=64 / minimum preset")
after_input = text.split("Q4M_FOCUS_INPUT_SENT", 1)[1] if "Q4M_FOCUS_INPUT_SENT" in text else ""
if "NSEventModifierFlagFunction" in after_input:
    sys.exit("NSEventModifierFlagFunction spammed after keypress")
print(f"[q4-metal] focus-check[cocoa] ok (steady_ticks={len(steady)}, key=1, fs=1, inFoc=1, setDrawableSize={drawable_counts[0]})")
PY

  cat > "$tmp_dir/home-reload/baseoq4/hud_reload.cfg" <<'CFG'
set com_residentGameModeSwitch 0
wait 20
set com_nextGameModule game_mp
reloadGameModule
wait 20
set com_nextGameModule game_sp
reloadGameModule
wait 20
set com_nextGameModule game_mp
reloadGameModule
wait 20
set com_nextGameModule game_sp
reloadGameModule
wait 20
set com_nextGameModule game_mp
reloadGameModule
wait 20
vid_restart
wait 15
vid_restart
wait 15
vid_restart
wait 15
vid_restart
wait 15
vid_restart
wait 15
quit
CFG

  local hud_log="$Q4M_LOGS/focus-hud-reload.log"
  say "focus-check: Cocoa MTL_HUD_ENABLED=1 reloadGameModule x5 + vid_restart x5"
  (
    cd "$Q4M_BUILD"
    run_with_timeout 90 env CI=1 MTL_HUD_ENABLED=1 Q4M_DEBUG=1 \
      "$client" \
      +set fs_basepath "$data_dir" \
      +set fs_homepath "$tmp_dir/home-reload" \
      +set fs_savepath "$tmp_dir/home-reload" \
      +set r_renderApi metal \
      +set r_fullscreen 0 \
      +set r_mode -1 +set r_customWidth 1280 +set r_customHeight 720 \
      +set r_swapInterval 0 \
      "${extra_args[@]}" \
      +exec hud_reload.cfg
  ) >"$hud_log" 2>&1 || die "focus-check: Cocoa MTL_HUD_ENABLED=1 reload stress failed (see $hud_log)"

  local reused_hud
  reused_hud="$(grep -cF "SDL3: reusing preserved Metal window" "$hud_log" || true)"
  (( reused_hud >= 5 )) || die "focus-check[hud-reload]: expected >= 5 preserved Metal window reuses, got $reused_hud"
  if grep -qE 'SIGSEGV|libMTLHud.*safeAreaInsets' "$hud_log"; then
    die "focus-check[hud-reload]: crash signature detected in $hud_log"
  fi
  say "focus-check[hud-reload] ok (reused=$reused_hud, vid_restart=5, MTL_HUD_ENABLED=1, exit=0)"

  mkdir -p "$tmp_dir/home-fs-reload/baseoq4"
  cat > "$tmp_dir/home-fs-reload/baseoq4/fs_reload.cfg" <<'CFG'
waitMsec 2000
set fs_game q4max
reloadEngine
waitMsec 1000
reloadEngine
waitMsec 1000
set fs_game baseoq4
reloadEngine menu
waitMsec 1000
echo Q4M_FS_RELOAD_DONE
quit
CFG

  local fs_reload_log="$Q4M_LOGS/focus-fs-reload.log"
  say "focus-check: Cocoa fullscreen ReloadEngine (mod switch + bare reload + menu restore) with MTL_HUD_ENABLED=1"
  (
    cd "$Q4M_BUILD"
    run_with_timeout 60 env CI=1 SDL_VIDEO_MAC_FULLSCREEN_SPACES=1 MTL_HUD_ENABLED=1 Q4M_DEBUG=1 \
      Q4M_PROBE_NO_KEYS=1 DYLD_INSERT_LIBRARIES="$tmp_dir/probe.dylib" \
      "$client" \
      +set fs_basepath "$data_dir" \
      +set fs_homepath "$tmp_dir/home-fs-reload" \
      +set fs_savepath "$tmp_dir/home-fs-reload" \
      +set r_renderApi metal \
      +set com_maxfps 240 \
      +set r_swapInterval 0 \
      +set r_fullscreen 1 \
      +set r_mode -2 \
      "${extra_args[@]}" \
      +exec fs_reload.cfg
  ) >"$fs_reload_log" 2>&1 || die "focus-check: Cocoa fullscreen ReloadEngine check failed (see $fs_reload_log)"

  python3 - "$fs_reload_log" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
if re.search(r"SIGSEGV|libMTLHud.*safeAreaInsets", text):
    sys.exit("crash signature detected in fullscreen ReloadEngine log")
reloads = text.count("============= ReloadEngine start =============")
reused = text.count("SDL3: reusing preserved Metal window")
skipped = text.count("SDL3: preserving active fullscreen window without transition")
if reloads < 3:
    sys.exit(f"expected >= 3 ReloadEngine starts, got {reloads}")
if reused != reloads:
    sys.exit(f"expected every ReloadEngine to reuse preserved Metal window ({reused}/{reloads})")
if skipped != reloads:
    sys.exit(f"expected every ReloadEngine to skip fullscreen transition ({skipped}/{reloads})")
pre_quit = text.split("Q4M_FS_RELOAD_DONE", 1)[0]
if "Q4M_FS_RELOAD_DONE" not in text:
    sys.exit("missing Q4M_FS_RELOAD_DONE marker before quit")
ticks = []
for m in re.finditer(r"Q4M_FOCUS_TICK [^\n]+", pre_quit):
    line = m.group(0)
    m_win = re.search(r"win=(0x[0-9a-fA-F]+|\(nil\)|0x0)", line)
    kv = {k: int(v) for k, v in re.findall(r"([a-zA-Z]+)=(\d+)", line)}
    kv["win"] = m_win.group(1) if m_win else ""
    ticks.append(kv)
fs_ticks = [t for t in ticks if t.get("t", 0) >= 2 and t.get("win") not in ("", "0x0", "(nil)")]
if len(fs_ticks) < 6:
    sys.exit(f"expected >= 6 steady/reload fullscreen ticks, got {len(fs_ticks)}")
wins = {t["win"] for t in fs_ticks}
if len(wins) != 1:
    sys.exit(f"NSWindow handle changed across ReloadEngine: {wins}")
if any(t.get("fs") != 1 or t.get("active") != 1 or t.get("key") != 1 for t in fs_ticks):
    sys.exit(f"dropped fullscreen/focus during ReloadEngine: {fs_ticks}")
drawables = [t.get("setDrawableSize", -1) for t in fs_ticks]
if len(set(drawables)) != 1:
    sys.exit(f"CAMetalLayer setDrawableSize thrashed across ReloadEngine: {drawables}")
print(f"[q4-metal] focus-check[fs-reload] ok (ticks={len(fs_ticks)}, reloads={reloads}, reused={reused}, skipped_fs_transition={skipped}, win={next(iter(wins))}, fs=1, setDrawableSize={drawables[0]})")
PY
  rm -rf "$tmp_dir"
}

cmd_soak_long() {
  [[ -x "$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}" ]] || die "missing build; run scripts/q4-metal.zsh build first"
  [[ -f "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" && -f "$Q4M_FIXTURE/q4base/pak001.pk4" ]] || cmd_fixture

  local target_frames="${Q4M_SOAK_LONG_FRAMES:-6000}"
  local target_minutes="${Q4M_SOAK_LONG_MINUTES:-3}"
  local target_restarts="${Q4M_SOAK_LONG_RESTARTS:-20}"
  local max_drift="${Q4M_SOAK_LONG_MAX_DRIFT:-5.0}"

  while (( $# > 0 )); do
    case "$1" in
      --frames)
        (( $# >= 2 )) || die "soak-long: --frames requires an integer"
        target_frames="$2"; shift 2 ;;
      --frames=*)
        target_frames="${1#*=}"; shift ;;
      --minutes)
        (( $# >= 2 )) || die "soak-long: --minutes requires a number"
        target_minutes="$2"; shift 2 ;;
      --minutes=*)
        target_minutes="${1#*=}"; shift ;;
      --restarts)
        (( $# >= 2 )) || die "soak-long: --restarts requires an integer"
        target_restarts="$2"; shift 2 ;;
      --restarts=*)
        target_restarts="${1#*=}"; shift ;;
      --max-drift)
        (( $# >= 2 )) || die "soak-long: --max-drift requires a percentage"
        max_drift="$2"; shift 2 ;;
      --max-drift=*)
        max_drift="${1#*=}"; shift ;;
      *)
        die "usage: scripts/q4-metal.zsh soak-long [--frames N] [--minutes M] [--restarts R] [--max-drift PCT]" ;;
    esac
  done

  [[ "$target_frames" == <-> && "$target_frames" -ge 200 ]] || die "soak-long: --frames must be an integer >= 200 (got '$target_frames')"
  [[ "$target_restarts" == <-> ]] || die "soak-long: --restarts must be a non-negative integer (got '$target_restarts')"
  python3 - "$target_minutes" "$max_drift" <<'PY' || die "soak-long: invalid numeric argument"
import sys
m = float(sys.argv[1])
d = float(sys.argv[2])
if m < 0.0 or d <= 0.0:
    sys.exit(1)
PY

  local client="$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}"
  local save_dir="$Q4M_WORK/smoke-save/soak-long"
  local log_file="$Q4M_LOGS/soak-long.log"
  local trace_file="$Q4M_LOGS/soak-long-flip-trace.txt"
  local keylog_file="$Q4M_LOGS/soak-long-keylog.txt"
  local rss_file="$Q4M_LOGS/soak-long-rss.csv"
  local summary_file="$Q4M_LOGS/soak-long-summary.json"
  mkdir -p "$Q4M_LOGS"

  say "soak-long: target frames>=$target_frames minutes>=$target_minutes restarts>=$target_restarts max_drift<=${max_drift}% (backend=$Q4M_BACKEND)"

  python3 - \
    "$UNAME_S" "$Q4M_BACKEND" "$Q4M_BUILD" "$client" "$Q4M_FIXTURE" "$Q4M_DEPS" \
    "$save_dir" "$log_file" "$trace_file" "$keylog_file" "$rss_file" "$summary_file" \
    "$target_frames" "$target_minutes" "$target_restarts" "$max_drift" <<'PY'
import json
import math
import os
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import time

(
    uname_s, backend, build_dir, client, fixture_dir, deps_dir,
    save_dir_s, log_file_s, trace_file_s, keylog_file_s, rss_file_s, summary_file_s,
    target_frames_s, target_minutes_s, target_restarts_s, max_drift_s,
) = sys.argv[1:17]

target_frames = int(target_frames_s)
target_minutes = float(target_minutes_s)
target_restarts = int(target_restarts_s)
max_drift = float(max_drift_s)
target_seconds = target_minutes * 60.0

FRAMES_PER_CYCLE = 180
CHUNK_CYCLES = 40

def write_soak_cfg(sdir: pathlib.Path, cycles: int, restarts: int, cfg_name: str):
    stem = cfg_name[:-4] if cfg_name.endswith(".cfg") else cfg_name
    restart_stride = max(1, cycles // restarts) if restarts > 0 else 0
    restarts_emitted = 0
    chunks = []
    cur = ["r_softParticles 1", "r_shadows 1"]
    in_chunk = 0
    for c in range(cycles):
        for sc in range(9):
            cur.append(f"q4mTestScene {sc}")
        if c % 3 == 0:
            cur.extend(["r_shadows 0", "q4mTestScene 0", "q4mTestScene 3", "r_shadows 1"])
        else:
            cur.extend(["r_gamma 0.8", "q4mTestScene 8", "r_gamma 1.4", "q4mTestScene 8", "r_gamma 1.0"])
        cur.append("wait 150")
        if restart_stride > 0 and restarts_emitted < restarts and ((c + 1) % restart_stride == 0):
            cur.append("vid_restart")
            restarts_emitted += 1
        in_chunk += 1
        if in_chunk >= CHUNK_CYCLES and c + 1 < cycles:
            chunks.append(cur)
            cur = []
            in_chunk = 0
    while restarts_emitted < restarts:
        cur.extend(["wait 20", "vid_restart"])
        restarts_emitted += 1
    cur.extend(["r_shadows 1", "q4mTestScene 8", "wait 30", "quit"])
    chunks.append(cur)

    for idx, ch_lines in enumerate(chunks):
        fname = cfg_name if idx == 0 else f"{stem}_c{idx}.cfg"
        if idx + 1 < len(chunks):
            ch_lines = list(ch_lines) + [f"exec {stem}_c{idx + 1}.cfg"]
        body = "\n".join(ch_lines) + "\n"
        for sub in ("q4base", "baseoq4"):
            d = sdir / sub
            d.mkdir(parents=True, exist_ok=True)
            (d / fname).write_text(body, encoding="utf-8")

def build_env(trace_path: str, keylog_path: str):
    env = dict(os.environ)
    env["SDL_VIDEODRIVER"] = "dummy"
    env["SDL_AUDIODRIVER"] = "dummy"
    env["CI"] = "1"
    env["Q4M_STATS"] = "200"
    if uname_s == "Linux":
        prev = env.get("LD_LIBRARY_PATH", "")
        env["LD_LIBRARY_PATH"] = f"{deps_dir}/lib" + (f":{prev}" if prev else "")
    else:
        env["Q4M_OFFSCREEN"] = "1"
    if trace_path:
        env["Q4M_FLIP_TRACE"] = trace_path
    else:
        env.pop("Q4M_FLIP_TRACE", None)
    if keylog_path:
        env["Q4M_KEYLOG"] = keylog_path
    else:
        env.pop("Q4M_KEYLOG", None)
    return env

def client_cmd(sdir: pathlib.Path, cfg_name: str):
    cmd = []
    if uname_s == "Linux":
        cmd = ["nice", "-n", "19"]
    cmd += [
        client,
        "+set", "fs_basepath", fixture_dir,
        "+set", "fs_savepath", str(sdir),
        "+set", "fs_validateOfficialPaks", "0",
        "+set", "g_allowAssetlessStartup", "1",
        "+set", "in_tty", "0",
        "+set", "r_renderApi", "metal",
        "+set", "com_skipIntroVideos", "1",
        "+set", "s_noSound", "1",
        "+set", "com_maxfps", "0",
        "+set", "com_hiddenWindowCap", "0",
        "+set", "r_swapInterval", "0",
        "+exec", cfg_name,
    ]
    return cmd

def sample_rss_kb(pid: int):
    if uname_s == "Linux":
        try:
            with open(f"/proc/{pid}/status", "r", encoding="utf-8", errors="ignore") as fh:
                for line in fh:
                    if line.startswith("VmRSS:"):
                        return int(line.split()[1])
        except OSError:
            return None
        return None
    try:
        out = subprocess.check_output(["ps", "-o", "rss=", "-p", str(pid)], text=True).strip()
        return int(out) if out else None
    except (subprocess.SubprocessError, ValueError):
        return None

cycles = max(1, math.ceil(target_frames / FRAMES_PER_CYCLE), target_restarts)
if target_seconds > 0.0:
    probe_dir = pathlib.Path(save_dir_s + "-probe")
    if probe_dir.exists():
        shutil.rmtree(probe_dir)
    probe_dir.mkdir(parents=True, exist_ok=True)
    probe_log = pathlib.Path(log_file_s + ".probe")
    probe_trace = pathlib.Path(trace_file_s + ".probe")
    if probe_trace.exists():
        probe_trace.unlink()
    probe_cycles = 64
    write_soak_cfg(probe_dir, probe_cycles, 0, "q4m_soak_probe.cfg")
    t0 = time.monotonic()
    with open(probe_log, "w", encoding="utf-8") as lf:
        rc = subprocess.call(
            client_cmd(probe_dir, "q4m_soak_probe.cfg"),
            cwd=build_dir, env=build_env(str(probe_trace), ""), stdout=lf, stderr=subprocess.STDOUT, timeout=180,
        )
    probe_wall = max(0.25, time.monotonic() - t0)
    shutil.rmtree(probe_dir, ignore_errors=True)
    if rc != 0:
        sys.stderr.write(f"[q4-metal] soak-long probe failed (rc={rc}); see {probe_log}\n")
        sys.exit(1)
    swaps = []
    if probe_trace.is_file():
        for ln in probe_trace.read_text(encoding="utf-8", errors="replace").splitlines():
            if ln.startswith("S "):
                parts = ln.split()
                if len(parts) >= 2:
                    try:
                        swaps.append(float(parts[1]))
                    except ValueError:
                        pass
        probe_trace.unlink(missing_ok=True)
    tail_cycles = 16
    tail_span = tail_cycles * FRAMES_PER_CYCLE
    if len(swaps) > tail_span + 60 and swaps[-31] > swaps[-31 - tail_span]:
        steady_sec = swaps[-31] - swaps[-31 - tail_span]
        sec_per_cycle = max(0.01, steady_sec / float(tail_cycles))
        half_span = (tail_cycles // 2) * FRAMES_PER_CYCLE
        if len(swaps) > half_span + 60 and swaps[-31] > swaps[-31 - half_span]:
            last_half_rate = max(0.01, (swaps[-31] - swaps[-31 - half_span]) / float(tail_cycles // 2))
            sec_per_cycle = min(sec_per_cycle, last_half_rate)
    elif len(swaps) >= 2 and swaps[-1] > swaps[0]:
        steady_sec = swaps[-1] - swaps[0]
        sec_per_cycle = max(0.01, steady_sec / float(probe_cycles))
    else:
        steady_sec = probe_wall
        sec_per_cycle = max(0.01, steady_sec / float(probe_cycles))
    time_cycles = math.ceil(target_seconds * 1.05 / sec_per_cycle)
    cycles = max(cycles, time_cycles)
    print(f"[q4-metal] soak-long: calibrated {sec_per_cycle:.3f}s/cycle (tail={steady_sec:.2f}s) -> scheduling {cycles} cycles")

save_dir = pathlib.Path(save_dir_s)
if save_dir.exists():
    shutil.rmtree(save_dir)
save_dir.mkdir(parents=True, exist_ok=True)
for p in (trace_file_s, keylog_file_s):
    if os.path.exists(p):
        os.remove(p)

write_soak_cfg(save_dir, cycles, target_restarts, "q4m_soak_long.cfg")

timeout_secs = max(300, int(target_seconds * 2.5 + 300))
rss_samples = []
t_start = time.monotonic()
with open(log_file_s, "w", encoding="utf-8") as lf:
    proc = subprocess.Popen(
        client_cmd(save_dir, "q4m_soak_long.cfg"),
        cwd=build_dir, env=build_env(trace_file_s, keylog_file_s),
        stdout=lf, stderr=subprocess.STDOUT,
    )
    while proc.poll() is None:
        elapsed = time.monotonic() - t_start
        if elapsed > timeout_secs:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            sys.stderr.write(f"[q4-metal] soak-long timed out after {elapsed:.1f}s\n")
            sys.exit(124)
        rss = sample_rss_kb(proc.pid)
        if rss is not None and rss > 0:
            rss_samples.append((elapsed, rss))
        time.sleep(1.0)
    rc = proc.returncode

elapsed_total = time.monotonic() - t_start

with open(rss_file_s, "w", encoding="utf-8") as rf:
    rf.write("elapsed_sec,rss_kb\n")
    for ts, kb in rss_samples:
        rf.write(f"{ts:.2f},{kb}\n")

if rc != 0:
    tail = pathlib.Path(log_file_s).read_text(encoding="utf-8", errors="replace").splitlines()[-40:]
    sys.stderr.write(f"[q4-metal] soak-long FAIL: exited {rc}\n" + "\n".join(tail) + "\n")
    sys.exit(1)

if target_seconds > 0.0 and elapsed_total < target_seconds * 0.85:
    sys.stderr.write(
        f"[q4-metal] soak-long FAIL: elapsed {elapsed_total:.1f}s < 85% of target {target_seconds:.1f}s\n"
    )
    sys.exit(1)

if len(rss_samples) < 4:
    sys.stderr.write(f"[q4-metal] soak-long FAIL: too few RSS samples ({len(rss_samples)})\n")
    sys.exit(1)

n = len(rss_samples)
if n >= 10:
    base_slice = [kb for _, kb in rss_samples[int(n * 0.15):max(int(n * 0.15) + 1, int(n * 0.35))]]
    final_slice = [kb for _, kb in rss_samples[int(n * 0.80):]]
else:
    base_slice = [rss_samples[1][1]]
    final_slice = [rss_samples[-1][1]]

base_rss = statistics.median(base_slice)
final_rss = statistics.median(final_slice)
peak_rss = max(kb for _, kb in rss_samples)
rss_drift = abs(final_rss - base_rss) / float(base_rss) * 100.0 if base_rss > 0 else 0.0

log_text = pathlib.Path(log_file_s).read_text(encoding="utf-8", errors="replace")
if "InsertText: buffer overflow" in log_text:
    sys.stderr.write("[q4-metal] soak-long FAIL: openQ4 command buffer overflow detected in log\n")
    sys.exit(1)
summary = {
    "backend": backend,
    "platform": uname_s,
    "cycles": cycles,
    "elapsed_sec": round(elapsed_total, 2),
    "rss_samples": n,
    "rss_baseline_kb": round(base_rss, 1),
    "rss_final_kb": round(final_rss, 1),
    "rss_peak_kb": peak_rss,
    "rss_drift_pct": round(rss_drift, 3),
}

if backend == "null":
    lines = [ln for ln in log_text.splitlines() if ln.startswith("q4m-null: frames=")]
    if not lines:
        sys.stderr.write("[q4-metal] soak-long FAIL: no q4m-null stats lines\n")
        sys.exit(1)
    total_frames = 0
    total_views3d = 0
    total_shadows = 0
    total_interactions = 0
    max_restarts = 0
    prev_r = -1
    prev_kv = None
    segments = []
    for ln in lines:
        kv = {tok.split("=", 1)[0]: int(tok.split("=", 1)[1]) for tok in ln.split()[1:] if "=" in tok}
        for bad_k in ("errors", "unknown_format", "upload_mismatch", "prog_skip"):
            if kv.get(bad_k, 1) != 0:
                sys.stderr.write(f"[q4-metal] soak-long FAIL: non-zero {bad_k} in: {ln}\n")
                sys.exit(1)
        r = kv.get("restarts", 0)
        max_restarts = max(max_restarts, r)
        if prev_kv is not None and (r != prev_r or kv.get("frames", 0) < prev_kv.get("frames", 0)):
            segments.append(prev_kv)
        prev_r = r
        prev_kv = kv
    if prev_kv is not None:
        segments.append(prev_kv)
    total_frames = sum(s.get("frames", 0) for s in segments)
    total_views3d = sum(s.get("views3d", 0) for s in segments)
    total_shadows = sum(s.get("shadows", 0) for s in segments)
    total_interactions = sum(s.get("interactions", 0) for s in segments)
    if total_frames < target_frames:
        sys.stderr.write(f"[q4-metal] soak-long FAIL: frames={total_frames} < target {target_frames}\n")
        sys.exit(1)
    if max_restarts < target_restarts:
        sys.stderr.write(f"[q4-metal] soak-long FAIL: restarts={max_restarts} < target {target_restarts}\n")
        sys.exit(1)
    if total_views3d <= 0 or total_shadows <= 0 or total_interactions <= 0:
        sys.stderr.write(f"[q4-metal] soak-long FAIL: missing 3D work (views3d={total_views3d} shadows={total_shadows} interactions={total_interactions})\n")
        sys.exit(1)
    summary.update({
        "frames": total_frames,
        "restarts": max_restarts,
        "views3d": total_views3d,
        "shadows": total_shadows,
        "interactions": total_interactions,
        "errors": 0,
        "prog_skip": 0,
    })
else:
    if re.search(r"Metal Validation|AGXMetal.*Error|MTLDebug.*failed|validation failed", log_text, re.I):
        sys.stderr.write("[q4-metal] soak-long FAIL: Metal validation error detected in log\n")
        sys.exit(1)
    shut_lines = [ln for ln in log_text.splitlines() if ln.startswith("q4m: shutdown ")]
    if len(shut_lines) < target_restarts + 1:
        sys.stderr.write(f"[q4-metal] soak-long FAIL: expected >= {target_restarts + 1} shutdown lines, got {len(shut_lines)}\n")
        sys.exit(1)
    total_frames = 0
    allocs = []
    for ln in shut_lines:
        if not ln.endswith("presenter_threads=0"):
            sys.stderr.write(f"[q4-metal] soak-long FAIL: leaked presenter thread: {ln}\n")
            sys.exit(1)
        if "pso_after_frame1=0 " not in ln:
            sys.stderr.write(f"[q4-metal] soak-long FAIL: non-zero pso_after_frame1: {ln}\n")
            sys.exit(1)
        if "prog_skip=0 " not in ln:
            sys.stderr.write(f"[q4-metal] soak-long FAIL: non-zero prog_skip: {ln}\n")
            sys.exit(1)
        mf = re.search(r"frames=(\d+)", ln)
        if mf:
            total_frames += int(mf.group(1))
        ma = re.search(r"alloc_bytes=(\d+)", ln)
        if ma:
            allocs.append(int(ma.group(1)))
    if total_frames < target_frames:
        sys.stderr.write(f"[q4-metal] soak-long FAIL: frames={total_frames} < target {target_frames}\n")
        sys.exit(1)
    if not allocs:
        sys.stderr.write("[q4-metal] soak-long FAIL: no alloc_bytes samples parsed from shutdown lines\n")
        sys.exit(1)
    base_alloc = allocs[1] if len(allocs) > 1 else allocs[0]
    final_alloc = allocs[-1]
    alloc_drift = abs(final_alloc - base_alloc) / float(base_alloc) * 100.0 if base_alloc > 0 else (0.0 if final_alloc == 0 else 100.0)
    summary.update({
        "frames": total_frames,
        "shutdowns": len(shut_lines),
        "alloc_baseline_bytes": base_alloc,
        "alloc_final_bytes": final_alloc,
        "alloc_drift_pct": round(alloc_drift, 3),
        "pso_after_frame1": 0,
        "prog_skip": 0,
        "presenter_threads": 0,
    })
    if alloc_drift > max_drift:
        pathlib.Path(summary_file_s).write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        sys.stderr.write(f"[q4-metal] soak-long FAIL: alloc_bytes drift {alloc_drift:.2f}% > {max_drift:.2f}%\n")
        sys.exit(1)

pathlib.Path(summary_file_s).write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
print(
    f"[q4-metal] soak-long[{backend}]: elapsed={elapsed_total:.1f}s frames={summary['frames']} "
    f"rss_base={base_rss/1024.0:.1f}MB rss_final={final_rss/1024.0:.1f}MB "
    f"rss_peak={peak_rss/1024.0:.1f}MB rss_drift={rss_drift:.2f}%"
)
if rss_drift > max_drift:
    sys.stderr.write(f"[q4-metal] soak-long FAIL: RSS drift {rss_drift:.2f}% > {max_drift:.2f}%\n")
    sys.exit(1)
PY

  if [[ -s "$keylog_file" ]]; then
    zsh "$ROOT/scripts/check-q4m-shaders.zsh" --keys-only "$keylog_file" \
      || die "soak-long: keylog validation failed on $keylog_file"
  fi
  [[ -s "$trace_file" ]] || die "soak-long: empty flip trace at $trace_file"
  python3 "$SHARED/applauncher/flipread.py" "$trace_file" --window 200 >/dev/null \
    || die "soak-long: flipread.py failed on $trace_file"
  say "soak-long ok (summary=$summary_file)"
}

cmd_ab() {
  local rounds=5
  local frames=300
  local width=3840
  local height=2160
  local data_dir=""
  local map_name=""
  local capped_fps=240
  local skip_vk_build=0
  local metal_only=0
  local dry_run=0

  while (( $# > 0 )); do
    case "$1" in
      --rounds)
        (( $# >= 2 )) || die "ab: --rounds requires an integer"
        rounds="$2"; shift 2 ;;
      --rounds=*)
        rounds="${1#*=}"; shift ;;
      --frames)
        (( $# >= 2 )) || die "ab: --frames requires an integer"
        frames="$2"; shift 2 ;;
      --frames=*)
        frames="${1#*=}"; shift ;;
      --width)
        (( $# >= 2 )) || die "ab: --width requires an integer"
        width="$2"; shift 2 ;;
      --width=*)
        width="${1#*=}"; shift ;;
      --height)
        (( $# >= 2 )) || die "ab: --height requires an integer"
        height="$2"; shift 2 ;;
      --height=*)
        height="${1#*=}"; shift ;;
      --data)
        (( $# >= 2 )) || die "ab: --data requires a directory"
        data_dir="$2"; shift 2 ;;
      --data=*)
        data_dir="${1#*=}"; shift ;;
      --map)
        (( $# >= 2 )) || die "ab: --map requires a map name"
        map_name="$2"; shift 2 ;;
      --map=*)
        map_name="${1#*=}"; shift ;;
      --capped-fps)
        (( $# >= 2 )) || die "ab: --capped-fps requires an integer"
        capped_fps="$2"; shift 2 ;;
      --capped-fps=*)
        capped_fps="${1#*=}"; shift ;;
      --skip-vk-build)
        skip_vk_build=1; shift ;;
      --metal-only)
        metal_only=1; shift ;;
      --dry-run)
        dry_run=1; shift ;;
      *)
        die "usage: scripts/q4-metal.zsh ab [--rounds N] [--frames N] [--width W] [--height H] [--data DIR] [--map MAP] [--capped-fps N] [--skip-vk-build] [--metal-only] [--dry-run]" ;;
    esac
  done

  [[ "$rounds" == <-> && "$rounds" -ge 1 ]] || die "ab: --rounds must be >= 1"
  [[ "$frames" == <-> && "$frames" -ge 50 ]] || die "ab: --frames must be >= 50"
  [[ "$width" == <-> && "$width" -ge 320 ]] || die "ab: --width must be >= 320"
  [[ "$height" == <-> && "$height" -ge 240 ]] || die "ab: --height must be >= 240"
  [[ "$capped_fps" == <-> ]] || die "ab: --capped-fps must be >= 0"
  if [[ -n "$map_name" ]]; then
    [[ -n "$data_dir" ]] || die "ab: --map requires --data <retail-dir>"
    [[ "$map_name" == [A-Za-z0-9_./-]## && "$map_name" != *..* ]] || die "ab: invalid --map name: $map_name"
  fi

  local ab_root="$Q4M_WORK/ab"
  local vk_src="$ab_root/vk-src"
  local vk_deps="$ab_root/vk-deps"
  local vk_build="$ab_root/vk-build"
  local ab_logs="$Q4M_LOGS/ab"
  mkdir -p "$ab_logs"

  if (( dry_run )); then
    python3 - "$SHARED/applauncher/flipread.py" <<'PY'
import pathlib, re, statistics, subprocess, sys, tempfile

flipread = sys.argv[1]
sample_log = (
    "MODE: -1, 3840 x 2160 windowed hz:N/A\n"
    "q4m: stats frames=100 fps=412.5 gpu_avg=1.42ms gpu_p99=1.88ms gpu_worst=2.10ms "
    "flip_p50=1.50ms flip_p99=2.10ms shown=100 dropped=0 late=0 draws=340 pso_after_frame1=0 "
    "prog_skip=0 ring_hw=1048576 alloc=128.00MB (134217728)\n"
    "OPENQ4_FRAME_TIMING_V1 map=none backend=vulkan profile=default cpuSamples=256 "
    "cpuP50Us=3200 cpuP95Us=3500 cpuP99Us=3900 gpuAvailable=1 gpuSamples=256 "
    "gpuP50Us=2100 gpuP95Us=2400 gpuP99Us=2700\n"
    "Vulkan: created swapchain 3840x2160 format=44 colorSpace=0 images=3 presentMode=0\n"
)
m_mode = re.search(r"^MODE:\s*-?\d+,\s*(\d+)\s*x\s*(\d+)\b", sample_log, re.M)
assert m_mode and f"{m_mode.group(1)}x{m_mode.group(2)}" == "3840x2160"
assert re.search(r"^MODE:\s*-?\d+,\s*(\d+)\s*x\s*(\d+)\b", "no mode line here\n", re.M) is None
m_vk = re.search(r"Vulkan:.*(?:created swapchain|extent=)\s*(\d+)x(\d+)", sample_log, re.I)
assert m_vk and f"{m_vk.group(1)}x{m_vk.group(2)}" == "3840x2160"
m_stat = re.search(
    r"^q4m: stats frames=(\d+) fps=([0-9.]+) gpu_avg=([0-9.]+)ms gpu_p99=([0-9.]+)ms "
    r"gpu_worst=([0-9.]+)ms flip_p50=([0-9.]+)ms flip_p99=([0-9.]+)ms .* "
    r"pso_after_frame1=(\d+) prog_skip=(\d+)",
    sample_log, re.M,
)
assert m_stat and float(m_stat.group(2)) == 412.5 and int(m_stat.group(8)) == 0
m_mark = re.search(
    r"OPENQ4_FRAME_TIMING_V1\s+map=(\S+)\s+backend=(\S+)\s+profile=(\S+)\s+"
    r"cpuSamples=(\d+)\s+cpuP50Us=(\d+)\s+cpuP95Us=(\d+)\s+cpuP99Us=(\d+)\s+"
    r"gpuAvailable=(\d+)\s+gpuSamples=(\d+)\s+gpuP50Us=(-?\d+)\s+gpuP95Us=(-?\d+)\s+gpuP99Us=(-?\d+)",
    sample_log,
)
assert m_mark and int(m_mark.group(12)) == 2700
with tempfile.TemporaryDirectory(prefix="q4m_ab_dry_") as td:
    tr = pathlib.Path(td) / "flip.txt"
    t = 100.0
    lines = []
    for _ in range(300):
        lines.append(f"S {t:.6f} 0 0\n")
        lines.append(f"F t {t:.6f} {t + 0.002:.6f} {t + 0.002:.6f} 0.000000 1 0.000000\n")
        t += 1.0 / 240.0
    tr.write_text("".join(lines), encoding="utf-8")
    res = subprocess.run([sys.executable, flipread, str(tr), "--window", "50"], text=True, capture_output=True)
    assert res.returncode == 0, res.stderr
    mh = re.search(r"held:\s+\d+\s+of\s+\d+\s+flips\s+\(([0-9.]+)%\)", res.stdout)
    assert mh and float(mh.group(1)) == 0.0
assert abs(statistics.median([420.1, 418.4, 425.0, 419.8, 422.3]) - 420.1) < 1e-6
def check_zero_csv(runs):
    return [r["label"] for r in runs if (r.get("csv_cpu_samples") or 0) == 0]
assert check_zero_csv([{"label": "r1-metal", "csv_cpu_samples": 256}]) == []
assert check_zero_csv([{"label": "r1-metal", "csv_cpu_samples": 0}]) == ["r1-metal"]
assert check_zero_csv([{"label": "r2-vulkan"}]) == ["r2-vulkan"]
print("[q4-metal] ab --dry-run ok (MODE/marker/flipread/csv-samples parser & aggregation self-check passed)")
PY
    return 0
  fi

  [[ "$UNAME_S" == Darwin ]] || die "ab: 4K Metal vs MoltenVK benchmark requires macOS (use --dry-run on Linux)"
  if [[ "${Q4M_AB_ALLOW_BUSY:-0}" != 1 ]]; then
    if pgrep -xi 'ioquakezero[.]arm64|ioquakelive[.]arm64|quakelive[.]exe|q2pro|ezquake|openq4|wine|wine64|wineserver' >/dev/null 2>&1; then
      die "ab: active game or Wine process detected; refusing to benchmark while Mac is busy (override with Q4M_AB_ALLOW_BUSY=1)"
    fi
  fi
  [[ -x "$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}" ]] || die "missing Metal build; run scripts/q4-metal.zsh build first"
  [[ -f "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" && -f "$Q4M_FIXTURE/q4base/pak001.pk4" ]] || cmd_fixture

  local base_path="$Q4M_FIXTURE"
  local assetless=1
  if [[ -n "$data_dir" ]]; then
    [[ -d "$data_dir" ]] || die "ab: --data directory not found: $data_dir"
    base_path="${data_dir:A}"
    assetless=0
  fi

  local vk_client="$vk_build/openQ4-client_${Q4M_ARCH_TAG}"
  if (( ! metal_only )) && { (( ! skip_vk_build )) || [[ ! -x "$vk_client" ]]; }; then
    say "ab: preparing isolated upstream Vulkan/MoltenVK scratch tree in $ab_root (never touching $Q4M_BUILD)"
    mkdir -p "$ab_root" "$vk_deps" "$vk_build"

    if [[ ! -d "$vk_src/.git" ]]; then
      rm -rf "$vk_src"
      if [[ -d "$Q4M_SRC/.git" ]]; then
        cp -R "$Q4M_SRC" "$vk_src"
        rm -rf "$vk_src/src/renderer/Metal" "$vk_src/.q4m-patch-stamp"
      else
        git clone --depth 1 --filter=blob:none --no-checkout "$OPENQ4_URL" "$vk_src"
        git -C "$vk_src" fetch --depth 1 origin "$OPENQ4_COMMIT"
        git -C "$vk_src" sparse-checkout set --no-cone "${Q4M_SPARSE_PATTERNS[@]}"
        git -C "$vk_src" -c advice.detachedHead=false checkout --detach "$OPENQ4_COMMIT"
      fi
    fi
    GIT_NO_LAZY_FETCH=1 git -C "$vk_src" reset --hard --quiet "$OPENQ4_COMMIT"
    GIT_NO_LAZY_FETCH=1 git -C "$vk_src" clean -fdq -e subprojects/
    local vk_head
    vk_head="$(GIT_NO_LAZY_FETCH=1 git -C "$vk_src" rev-parse HEAD)"
    [[ "$vk_head" == "$OPENQ4_COMMIT" ]] || die "ab: vk-src HEAD mismatch ($vk_head != $OPENQ4_COMMIT)"

    local vk_sdl_stamp="$vk_deps/.sdl3-vk-stamp"
    local want_sdl_stamp="sdl3=${SDL3_VER}:${SDL3_SHA256};vulkan=1;macos=$MACOSX_DEPLOYMENT_TARGET"
    if [[ "$(cat "$vk_sdl_stamp" 2>/dev/null || true)" != "$want_sdl_stamp" ]]; then
      local sdl_tgz="$Q4M_DEPS_TARBALLS/SDL3-${SDL3_VER}.tar.gz"
      fetch_tarball "$SDL3_URL" "$sdl_tgz" "$SDL3_SHA256"
      local sdl_src="$ab_root/sdl3-src"
      local sdl_bld="$ab_root/sdl3-build"
      rm -rf "$sdl_src" "$sdl_bld" "$ab_root/SDL3-${SDL3_VER}"
      tar -xzf "$sdl_tgz" -C "$ab_root"
      mv "$ab_root/SDL3-${SDL3_VER}" "$sdl_src"
      say "ab: building scratch Vulkan+Metal SDL3 ${SDL3_VER} in $vk_deps"
      cmake -S "$sdl_src" -B "$sdl_bld" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$vk_deps" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
        -DSDL_SHARED=ON \
        -DSDL_STATIC=OFF \
        -DSDL_OPENGL=OFF \
        -DSDL_OPENGLES=OFF \
        -DSDL_VULKAN=ON \
        -DSDL_METAL=ON \
        -DSDL_TESTS=OFF \
        -DSDL_EXAMPLES=OFF
      ninja -C "$sdl_bld" -j "$Q4M_JOBS" install
      install_name_tool -id "@rpath/libSDL3.0.dylib" "$vk_deps/lib/libSDL3.0.dylib"
      codesign --force --sign - "$vk_deps/lib/libSDL3.0.dylib"
      print -r -- "$want_sdl_stamp" > "$vk_sdl_stamp"
    fi
    cp -f "$vk_src/subprojects/packagefiles/sdl3/include/SDL3"/SDL_openq4_*.h "$vk_deps/include/SDL3/"

    local mvk_dir="$vk_deps/moltenvk"
    if [[ ! -f "$mvk_dir/libMoltenVK.dylib" ]]; then
      say "ab: staging pinned Khronos MoltenVK v1.4.1 via upstream prepare_macos_moltenvk.sh"
      bash "$vk_src/tools/build/prepare_macos_moltenvk.sh" \
        --output-dir "$mvk_dir" \
        --cache-dir "$Q4M_DEPS_TARBALLS"
    fi

    (
      cd "$vk_src"
      GIT_NO_LAZY_FETCH=1 run_meson subprojects download rmlui jsoncpp libtess2 zlib-ng glslang
    )

    local vk_pkg_cfg="$vk_deps/lib/pkgconfig:$Q4M_DEPS/openal-soft/lib/pkgconfig"
    local -a vk_meson_args=(
      --backend ninja
      --buildtype=release
      -Dbuild_renderer_vk=true
      -Dbuild_renderer_gl=false
      -Dbuild_renderer_gles=disabled
      -Dopenxr=disabled
      -Dplatform_backend=sdl3
      -Dbuild_native_tests=false
      -Duse_pch=true
      -Dmacos_openal_provider=system
    )
    local vk_conf_key="${(j: :)vk_meson_args}|pkg=${vk_pkg_cfg}"
    if [[ ! -f "$vk_build/build.ninja" || "$(cat "$vk_build/.vk-conf" 2>/dev/null || true)" != "$vk_conf_key" ]]; then
      local -a setup_cmd=(setup)
      [[ -f "$vk_build/meson-private/coredata.dat" ]] && setup_cmd+=(--reconfigure)
      say "ab: configuring scratch upstream Vulkan build in $vk_build"
      PKG_CONFIG_PATH="$vk_pkg_cfg" GIT_NO_LAZY_FETCH=1 \
        run_meson "${setup_cmd[@]}" "$vk_build" "$vk_src" "${vk_meson_args[@]}"
      print -r -- "$vk_conf_key" > "$vk_build/.vk-conf"
    fi

    say "ab: compiling scratch upstream Vulkan build (-j $Q4M_JOBS)"
    GIT_NO_LAZY_FETCH=1 ninja -C "$vk_build" -j "$Q4M_JOBS"

    local vk_mod="$vk_build/src/renderer/Vulkan/renderer-vk_${Q4M_ARCH_TAG}.dylib"
    [[ -f "$vk_mod" ]] || vk_mod="$vk_build/renderer-vk_${Q4M_ARCH_TAG}.dylib"
    local vk_game="$vk_build/content/baseoq4/game_${Q4M_ARCH_TAG}.dylib"
    [[ -f "$vk_game" ]] || vk_game="$vk_build/game_${Q4M_ARCH_TAG}.dylib"
    [[ -x "$vk_client" && -f "$vk_mod" && -f "$vk_game" ]] || die "ab: missing scratch Vulkan build outputs in $vk_build"

    [[ "${vk_mod:A}" == "${vk_build:A}/renderer-vk_${Q4M_ARCH_TAG}.dylib" ]] \
      || ln -sfn "${vk_mod:A}" "$vk_build/renderer-vk_${Q4M_ARCH_TAG}.dylib"
    [[ "${vk_game:A}" == "${vk_build:A}/game_${Q4M_ARCH_TAG}.dylib" ]] \
      || ln -sfn "${vk_game:A}" "$vk_build/game_${Q4M_ARCH_TAG}.dylib"
    ln -sfn "${vk_deps:A}/lib/libSDL3.0.dylib" "$vk_build/libSDL3.0.dylib"
    ln -sfn "${Q4M_DEPS:A}/openal-soft/lib/libopenal.1.dylib" "$vk_build/libopenal.1.dylib"
    cp -f "$mvk_dir/libMoltenVK.dylib" "$vk_build/libMoltenVK.dylib"
    darwin_normalize_rpaths "$vk_client" client
    darwin_normalize_rpaths "${vk_mod:A}" module
    darwin_normalize_rpaths "${vk_game:A}" module
  fi

  say "ab: running $rounds interleaved round(s) at ${width}x${height} (${frames} measured frames/round, com_maxfps 0)"

  python3 - \
    "$ROOT" "$Q4M_BUILD" "$vk_build" "$Q4M_ARCH_TAG" "$base_path" "$assetless" \
    "$map_name" "$rounds" "$frames" "$width" "$height" "$capped_fps" \
    "$metal_only" "$ab_logs" "$OPENQ4_COMMIT" <<'PY'
import csv
import ctypes
import datetime
import json
import os
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import time

(
    root_s, mtl_build_s, vk_build_s, arch_tag, base_path, assetless_s,
    map_name, rounds_s, frames_s, width_s, height_s, capped_fps_s,
    metal_only_s, ab_logs_s, pin_commit,
) = sys.argv[1:16]

assetless = int(assetless_s)
rounds = int(rounds_s)
frames = int(frames_s)
width = int(width_s)
height = int(height_s)
capped_fps = int(capped_fps_s)
metal_only = int(metal_only_s)
ab_logs = pathlib.Path(ab_logs_s)
ab_logs.mkdir(parents=True, exist_ok=True)
flipread = str(pathlib.Path(root_s).parent / "shared" / "applauncher" / "flipread.py")

def host_info():
    def cmd(a):
        try:
            return subprocess.check_output(a, text=True).strip()
        except Exception:
            return "unknown"
    return {
        "timestamp_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "timestamp_local": datetime.datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S %Z"),
        "uptime": cmd(["uptime"]),
        "cpu": cmd(["sysctl", "-n", "machdep.cpu.brand_string"]),
        "ncpu": cmd(["sysctl", "-n", "hw.ncpu"]),
        "macos": cmd(["sw_vers", "-productVersion"]),
        "macos_build": cmd(["sw_vers", "-buildVersion"]),
        "openq4_commit": pin_commit,
    }

def write_ab_cfg(save_dir: pathlib.Path, measure_frames: int, cfg_name: str, use_map: str):
    lines = []
    if use_map:
        lines += [f"devmap {use_map}", "wait 120"]
    else:
        lines += ["testGUI guis/q4m_test.gui", "wait 60"]
    lines += [
        "echo Q4M_AB_BEGIN",
        f"wait {measure_frames}",
        'rendererBenchmarkCapture "ab_trace.csv"',
        "gfxInfo",
        "echo Q4M_AB_END",
        "quit",
    ]
    body = "\n".join(lines) + "\n"
    for sub in ("q4base", "baseoq4"):
        d = save_dir / sub
        d.mkdir(parents=True, exist_ok=True)
        (d / cfg_name).write_text(body, encoding="utf-8")

def find_trace_csv(save_dir: pathlib.Path):
    for cand in (save_dir / "baseoq4" / "ab_trace.csv", save_dir / "q4base" / "ab_trace.csv"):
        if cand.is_file():
            return cand
    for p in save_dir.rglob("ab_trace.csv"):
        return p
    return None

def parse_csv_metrics(csv_path: pathlib.Path):
    cpu_us = []
    gpu_us = []
    with open(csv_path, "r", encoding="utf-8", errors="replace") as fh:
        rdr = csv.DictReader(fh)
        for row in rdr:
            try:
                cu = int(row.get("cpuUs", "0") or 0)
                if cu > 0:
                    cpu_us.append(cu)
                if int(row.get("gpuValid", "0") or 0) == 1:
                    gu = int(row.get("gpuUs", "0") or 0)
                    if gu > 0:
                        gpu_us.append(gu)
            except ValueError:
                pass
    def pct(vals, p):
        if not vals:
            return None
        s = sorted(vals)
        idx = min(len(s) - 1, max(0, int((len(s) - 1) * p)))
        return s[idx] / 1000.0
    out = {
        "csv_cpu_samples": len(cpu_us),
        "csv_cpu_avg_ms": (sum(cpu_us) / len(cpu_us) / 1000.0) if cpu_us else None,
        "csv_cpu_p50_ms": pct(cpu_us, 0.50),
        "csv_cpu_p99_ms": pct(cpu_us, 0.99),
        "csv_fps": (1_000_000.0 / (sum(cpu_us) / len(cpu_us))) if cpu_us else None,
        "csv_gpu_samples": len(gpu_us),
        "csv_gpu_avg_ms": (sum(gpu_us) / len(gpu_us) / 1000.0) if gpu_us else None,
        "csv_gpu_p50_ms": pct(gpu_us, 0.50),
        "csv_gpu_p99_ms": pct(gpu_us, 0.99),
    }
    return out

def parse_flipread(trace_path: pathlib.Path, window: int):
    if not trace_path.is_file() or trace_path.stat().st_size == 0:
        return {"ok": False, "output": "missing trace"}
    res = subprocess.run([sys.executable, flipread, str(trace_path), "--window", str(window)],
                         text=True, capture_output=True)
    held_pct = None
    m = re.search(r"held:\s+\d+\s+of\s+\d+\s+flips\s+\(([0-9.]+)%\)", res.stdout)
    if m:
        held_pct = float(m.group(1))
    return {"ok": res.returncode == 0, "held_pct": held_pct, "output": res.stdout.strip()}

def darwin_backing_scale():
    try:
        cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
        cg.CGMainDisplayID.restype = ctypes.c_uint32
        cg.CGDisplayCopyDisplayMode.argtypes = [ctypes.c_uint32]
        cg.CGDisplayCopyDisplayMode.restype = ctypes.c_void_p
        cg.CGDisplayModeGetWidth.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeGetWidth.restype = ctypes.c_size_t
        cg.CGDisplayModeGetPixelWidth.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeGetPixelWidth.restype = ctypes.c_size_t
        cg.CGDisplayModeRelease.argtypes = [ctypes.c_void_p]
        did = cg.CGMainDisplayID()
        mode = cg.CGDisplayCopyDisplayMode(did)
        if not mode:
            return 1.0
        try:
            lw = cg.CGDisplayModeGetWidth(mode)
            pw = cg.CGDisplayModeGetPixelWidth(mode)
            return float(pw) / float(lw) if lw > 0 and pw > 0 else 1.0
        finally:
            cg.CGDisplayModeRelease(mode)
    except Exception:
        return 1.0

backing_scale = darwin_backing_scale()

def run_side(side: str, label: str, measure_frames: int, max_fps: int):
    bdir = mtl_build_s if side == "metal" else vk_build_s
    client = str(pathlib.Path(bdir) / f"openQ4-client_{arch_tag}")
    save_dir = ab_logs / f"save-{label}"
    if save_dir.exists():
        shutil.rmtree(save_dir)
    save_dir.mkdir(parents=True, exist_ok=True)
    log_path = ab_logs / f"{label}.log"
    trace_path = ab_logs / f"{label}-flip.txt"
    if trace_path.exists():
        trace_path.unlink()

    write_ab_cfg(save_dir, measure_frames, "q4m_ab.cfg", map_name)

    env = dict(os.environ)
    env["SDL_AUDIODRIVER"] = "dummy"
    env["CI"] = "1"
    env.pop("Q4M_DEBUG", None)
    env.pop("Q4M_FLIP_TRACE", None)
    if side == "metal":
        env["SDL_VIDEODRIVER"] = "dummy"
        env["Q4M_OFFSCREEN"] = f"{width}x{height}"
        env["Q4M_STATS"] = "100"
        if max_fps > 0:
            env["Q4M_FLIP_TRACE"] = str(trace_path)
        win_w, win_h = width, height
    else:
        env.pop("SDL_VIDEODRIVER", None)
        env.pop("Q4M_OFFSCREEN", None)
        env.pop("Q4M_STATS", None)
        win_w = max(320, int(round(width / backing_scale)))
        win_h = max(240, int(round(height / backing_scale)))

    cmd = [
        client,
        "+set", "fs_basepath", base_path,
        "+set", "fs_savepath", str(save_dir),
        "+set", "fs_validateOfficialPaks", "0" if assetless else "1",
        "+set", "in_tty", "0",
        "+set", "r_renderApi", "metal" if side == "metal" else "vulkan",
        "+set", "com_skipIntroVideos", "1",
        "+set", "s_noSound", "1",
        "+set", "r_mode", "-1",
        "+set", "r_windowWidth", str(win_w),
        "+set", "r_windowHeight", str(win_h),
        "+set", "r_customWidth", str(width),
        "+set", "r_customHeight", str(height),
        "+set", "r_fullscreen", "0",
        "+set", "r_hiddenWindow", "1",
        "+set", "com_hiddenWindowCap", "0",
        "+set", "com_maxfps", str(max_fps),
        "+set", "r_swapInterval", "0",
        "+set", "r_postAA", "0",
        "+set", "r_multiSamples", "0",
        "+set", "r_rendererMetrics", "1",
        "+set", "r_rendererGpuTimers", "1",
    ]
    if assetless:
        cmd += ["+set", "g_allowAssetlessStartup", "1"]
    if side == "vulkan":
        cmd += ["+set", "r_vkHiddenWindowPresent", "0"]
    cmd += ["+exec", "q4m_ab.cfg"]

    t0 = time.monotonic()
    with open(log_path, "w", encoding="utf-8") as lf:
        rc = subprocess.call(cmd, cwd=bdir, env=env, stdout=lf, stderr=subprocess.STDOUT, timeout=300)
    wall_s = time.monotonic() - t0
    txt = log_path.read_text(encoding="utf-8", errors="replace")

    rec = {
        "side": side,
        "label": label,
        "rc": rc,
        "wall_sec": round(wall_s, 3),
        "errors": 0 if rc == 0 else 1,
        "width": width,
        "height": height,
        "csv_cpu_samples": 0,
    }
    if rc != 0:
        rec["tail"] = "\n".join(txt.splitlines()[-20:])
        return rec

    m_marker = re.search(
        r"OPENQ4_FRAME_TIMING_V1\s+map=(\S+)\s+backend=(\S+)\s+profile=(\S+)\s+"
        r"cpuSamples=(\d+)\s+cpuP50Us=(\d+)\s+cpuP95Us=(\d+)\s+cpuP99Us=(\d+)\s+"
        r"gpuAvailable=(\d+)\s+gpuSamples=(\d+)\s+gpuP50Us=(-?\d+)\s+gpuP95Us=(-?\d+)\s+gpuP99Us=(-?\d+)",
        txt,
    )
    if m_marker:
        rec["timing_marker"] = {
            "backend": m_marker.group(2),
            "cpu_samples": int(m_marker.group(4)),
            "cpu_p50_ms": int(m_marker.group(5)) / 1000.0,
            "cpu_p95_ms": int(m_marker.group(6)) / 1000.0,
            "cpu_p99_ms": int(m_marker.group(7)) / 1000.0,
            "gpu_available": int(m_marker.group(8)),
            "gpu_samples": int(m_marker.group(9)),
            "gpu_p50_ms": int(m_marker.group(10)) / 1000.0 if int(m_marker.group(10)) >= 0 else None,
            "gpu_p99_ms": int(m_marker.group(12)) / 1000.0 if int(m_marker.group(12)) >= 0 else None,
        }

    csv_path = find_trace_csv(save_dir)
    if csv_path is not None:
        rec.update(parse_csv_metrics(csv_path))

    m_mode = re.search(r"^MODE:\s*-?\d+,\s*(\d+)\s*x\s*(\d+)\b", txt, re.M)
    if m_mode:
        rec["observed_res"] = f"{m_mode.group(1)}x{m_mode.group(2)}"

    rec["fps"] = rec.get("csv_fps")
    if side == "metal":
        stats = re.findall(
            r"^q4m: stats frames=(\d+) fps=([0-9.]+) gpu_avg=([0-9.]+)ms gpu_p99=([0-9.]+)ms "
            r"gpu_worst=([0-9.]+)ms flip_p50=([0-9.]+)ms flip_p99=([0-9.]+)ms .* "
            r"pso_after_frame1=(\d+) prog_skip=(\d+)",
            txt, re.M,
        )
        if stats:
            steady = stats[1:] if len(stats) > 1 else stats
            rec["q4m_fps"] = statistics.median(float(s[1]) for s in steady)
            rec["gpu_avg_ms"] = statistics.median(float(s[2]) for s in steady)
            rec["gpu_p99_ms"] = statistics.median(float(s[3]) for s in steady)
            rec["gpu_complete_p50_ms"] = statistics.median(float(s[5]) for s in steady)
            rec["gpu_complete_p99_ms"] = statistics.median(float(s[6]) for s in steady)
            rec["pso_after_frame1"] = max(int(s[7]) for s in stats)
            rec["prog_skip"] = max(int(s[8]) for s in stats)
        if max_fps > 0:
            win = 50 if measure_frames < 500 else 100
            rec["flipread"] = parse_flipread(trace_path, win)
    else:
        if "observed_res" not in rec:
            m_ext = re.search(r"Vulkan:.*(?:created swapchain|extent=)\s*(\d+)x(\d+)", txt, re.I)
            if m_ext:
                rec["observed_res"] = f"{m_ext.group(1)}x{m_ext.group(2)}"
        rec["gpu_avg_ms"] = rec.get("csv_gpu_avg_ms")
        rec["gpu_p99_ms"] = rec.get("csv_gpu_p99_ms") or (rec.get("timing_marker") or {}).get("gpu_p99_ms")

    want_res = f"{width}x{height}"
    obs_res = rec.get("observed_res")
    if obs_res != want_res:
        rec["res_mismatch"] = f"observed {obs_res or 'missing'} != requested {want_res}"

    return rec

meta = host_info()
meta["resolution"] = f"{width}x{height}"
meta["rounds"] = rounds
meta["measured_frames"] = frames
meta["workload"] = f"map:{map_name}" if map_name else "fixture:testGUI(guis/q4m_test.gui)"

metal_runs = []
vulkan_runs = []
for r in range(1, rounds + 1):
    print(f"[q4-metal] ab: round {r}/{rounds} -> metal")
    mr = run_side("metal", f"r{r}-metal", frames, 0)
    metal_runs.append(mr)
    if mr["rc"] != 0:
        sys.stderr.write(f"[q4-metal] ab FAIL: metal round {r} exited {mr['rc']}\n{mr.get('tail','')}\n")
        sys.exit(1)
    if not metal_only:
        print(f"[q4-metal] ab: round {r}/{rounds} -> vulkan (MoltenVK)")
        vr = run_side("vulkan", f"r{r}-vulkan", frames, 0)
        vulkan_runs.append(vr)
        if vr["rc"] != 0:
            sys.stderr.write(f"[q4-metal] ab FAIL: vulkan round {r} exited {vr['rc']}\n{vr.get('tail','')}\n")
            sys.exit(1)

capped_result = None
if capped_fps > 0:
    print(f"[q4-metal] ab: running Metal off-screen capped GPU-completion check (com_maxfps {capped_fps}, r_swapInterval 0, 1200 frames)")
    capped_result = run_side("metal", f"capped-{capped_fps}", 1200, capped_fps)
    if capped_result["rc"] != 0:
        sys.stderr.write(f"[q4-metal] ab FAIL: off-screen capped run exited {capped_result['rc']}\n")
        sys.exit(1)

def agg(runs, key):
    vals = [r[key] for r in runs if r.get(key) is not None]
    if not vals:
        return None
    return {
        "median": round(statistics.median(vals), 3),
        "min": round(min(vals), 3),
        "max": round(max(vals), 3),
        "values": [round(v, 3) for v in vals],
    }

def fmt(a, unit=""):
    if not a:
        return "n/a"
    return f"{a['median']:.2f}{unit} ({a['min']:.2f}..{a['max']:.2f})"

report = {
    "meta": meta,
    "metal": {
        "runs": metal_runs,
        "fps": agg(metal_runs, "fps"),
        "q4m_stats_fps": agg(metal_runs, "q4m_fps"),
        "cpu_p50_ms": agg(metal_runs, "csv_cpu_p50_ms"),
        "cpu_p99_ms": agg(metal_runs, "csv_cpu_p99_ms"),
        "gpu_avg_ms": agg(metal_runs, "gpu_avg_ms"),
        "gpu_p99_ms": agg(metal_runs, "gpu_p99_ms"),
        "gpu_complete_p50_ms": agg(metal_runs, "gpu_complete_p50_ms"),
        "gpu_complete_p99_ms": agg(metal_runs, "gpu_complete_p99_ms"),
        "pso_after_frame1_max": max((r.get("pso_after_frame1", 0) for r in metal_runs), default=0),
        "prog_skip_max": max((r.get("prog_skip", 0) for r in metal_runs), default=0),
    },
    "vulkan": None if metal_only else {
        "runs": vulkan_runs,
        "fps": agg(vulkan_runs, "fps"),
        "cpu_p50_ms": agg(vulkan_runs, "csv_cpu_p50_ms"),
        "cpu_p99_ms": agg(vulkan_runs, "csv_cpu_p99_ms"),
        "gpu_avg_ms": agg(vulkan_runs, "gpu_avg_ms"),
        "gpu_p99_ms": agg(vulkan_runs, "gpu_p99_ms"),
    },
    "capped_check": capped_result,
}

json_path = ab_logs / "ab-report.json"
md_path = ab_logs / "ab-report.md"
json_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

md = [
    f"# 4K A/B Benchmark: Native Metal 3 vs MoltenVK ({meta['resolution']})",
    "",
    f"- Measured: `{meta['timestamp_local']}` (`{meta['timestamp_utc']}`)",
    f"- Host: `{meta['cpu']}` ({meta['ncpu']} cores), macOS `{meta['macos']}` (`{meta['macos_build']}`)",
    f"- Load: `{meta['uptime']}`",
    f"- Pinned openQ4: `{pin_commit[:8]}`, workload: `{meta['workload']}`, `{rounds}` interleaved rounds x `{frames}` frames (`com_maxfps 0`, `r_swapInterval 0`, `com_hiddenWindowCap 0`)",
    "",
    "| Metric | Native Metal 3 (`r_renderApi metal`) | MoltenVK (`r_renderApi vulkan`) |",
    "|---|---|---|",
    f"| FPS (`ab_trace.csv` post-warmup, median, range) | {fmt(report['metal']['fps'])} | {fmt(report['vulkan']['fps']) if report['vulkan'] else 'skipped'} |",
    f"| CPU p50 (`ab_trace.csv`, ms) | {fmt(report['metal']['cpu_p50_ms'], ' ms')} | {fmt(report['vulkan']['cpu_p50_ms'], ' ms') if report['vulkan'] else 'skipped'} |",
    f"| CPU p99 (`ab_trace.csv`, ms) | {fmt(report['metal']['cpu_p99_ms'], ' ms')} | {fmt(report['vulkan']['cpu_p99_ms'], ' ms') if report['vulkan'] else 'skipped'} |",
    f"| GPU avg (Metal `Q4M_STATS` vs Vulkan `VK_GpuFrameTiming`, ms) | {fmt(report['metal']['gpu_avg_ms'], ' ms')} | {fmt(report['vulkan']['gpu_avg_ms'], ' ms') if report['vulkan'] else 'skipped'} |",
    f"| GPU p99 (Metal `Q4M_STATS` vs Vulkan `VK_GpuFrameTiming`, ms) | {fmt(report['metal']['gpu_p99_ms'], ' ms')} | {fmt(report['vulkan']['gpu_p99_ms'], ' ms') if report['vulkan'] else 'skipped'} |",
    f"| Metal `Q4M_STATS` FPS (extra) | {fmt(report['metal']['q4m_stats_fps'])} | n/a |",
    f"| Metal off-screen GPU completion p50 / p99 (ms, not display flip) | {fmt(report['metal']['gpu_complete_p50_ms'], ' ms')} / {fmt(report['metal']['gpu_complete_p99_ms'], ' ms')} | n/a |",
    f"| `pso_after_frame1` / `prog_skip` | {report['metal']['pso_after_frame1_max']} / {report['metal']['prog_skip_max']} | n/a |",
]
if capped_result:
    fr = capped_result.get("flipread") or {}
    md.append("")
    md.append(
        f"- Off-screen capped GPU completion check (`com_maxfps {capped_fps}`, `r_swapInterval 0`; "
        f"not display flips, see on-screen runbook for true `CAMetalLayer` held%): "
        f"paced_fps={capped_result.get('q4m_fps')}, cpu_p50_ms={capped_result.get('csv_cpu_p50_ms')}, "
        f"over_7.5ms={fr.get('held_pct')}%, pso_after_frame1={capped_result.get('pso_after_frame1')}"
    )
md_text = "\n".join(md) + "\n"
md_path.write_text(md_text, encoding="utf-8")
print(md_text)

if report["metal"]["pso_after_frame1_max"] != 0:
    sys.stderr.write("[q4-metal] ab FAIL: non-zero pso_after_frame1 in Metal runs\n")
    sys.exit(1)
mismatches = [
    f"{r['label']}: {r['res_mismatch']}"
    for r in (metal_runs + vulkan_runs + ([capped_result] if capped_result else []))
    if r.get("res_mismatch")
]
if mismatches:
    sys.stderr.write("[q4-metal] ab FAIL: resolution mismatch (" + "; ".join(mismatches) + ")\n")
    sys.exit(1)
missing_csv = [
    r["label"]
    for r in (metal_runs + vulkan_runs + ([capped_result] if capped_result else []))
    if (r.get("csv_cpu_samples") or 0) == 0
]
if missing_csv:
    sys.stderr.write(
        "[q4-metal] ab FAIL: missing or empty ab_trace.csv (csv_cpu_samples == 0) in: "
        + ", ".join(missing_csv) + "\n"
    )
    sys.exit(1)
if capped_result:
    fr = capped_result.get("flipread") or {}
    if not fr.get("ok") or fr.get("held_pct") is None or fr["held_pct"] > 1.0:
        sys.stderr.write(f"[q4-metal] ab FAIL: off-screen capped >7.5ms completion share={fr.get('held_pct')}% (> 1.0%)\n")
        sys.exit(1)
print(f"[q4-metal] ab ok (report={md_path}, json={json_path})")
PY
}

cmd_shot() {
  [[ -x "$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}" ]] || die "missing build; run scripts/q4-metal.zsh build first"
  [[ -f "$Q4M_FIXTURE/q4base/q4m_shot.cfg" && -f "$Q4M_FIXTURE/q4base/q4m_gamma_fb.cfg" && -f "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" ]] || cmd_fixture

  mkdir -p "$Q4M_WORK/build" "$Q4M_SHOTS"
  local pngcheck="$Q4M_WORK/build/pngcheck"
  say "shot: building pngcheck"
  run_throttled cc -std=c99 -O2 -Wall -Wextra -Werror \
    "$Q4M_OVERLAY_DIR/tools/pngcheck.c" -lz -lm -o "$pngcheck"

  local keylog_file="$Q4M_LOGS/shot-keylog.txt"
  say "shot: running off-screen screenshot sequence (q4m_shot.cfg, Q4M_INPLACE_GAMMA=1)"
  run_headless_client shot-metal metal ok q4m_shot.cfg 180 "" "$keylog_file" "Q4M_INPLACE_GAMMA=1"

  local keylog_fb="$Q4M_LOGS/shot-gamma-fb-keylog.txt"
  say "shot: running fallback gamma sweep (q4m_gamma_fb.cfg, Q4M_INPLACE_GAMMA=0)"
  run_headless_client shot-gamma-fb metal ok q4m_gamma_fb.cfg 120 "" "$keylog_fb" "Q4M_INPLACE_GAMMA=0"

  cat >"$Q4M_FIXTURE/q4base/q4m_msaa4.cfg" <<'CFG'
r_multiSamples 4
vid_restart
wait 10
r_shadows 1
r_softParticles 1
r_skipNewAmbient 0
r_skipPostProcess 0
q4mTestScene 6 "screenshots/q4m_msaa4_scene6.png"
q4mTestScene 7 "screenshots/q4m_msaa4_scene7.png"
q4mTestScene 8 "screenshots/q4m_msaa4_scene8.png"
r_screenFraction 75
q4mTestScene 8 "screenshots/q4m_msaa4_scaled.png"
r_screenFraction 100
wait 5
quit
CFG
  local keylog_msaa4="$Q4M_LOGS/shot-msaa4-keylog.txt"
  say "shot: running MSAA 4x scene sweep (q4m_msaa4.cfg, scenes 6..8)"
  run_headless_client shot-msaa4 metal ok q4m_msaa4.cfg 120 "" "$keylog_msaa4" "Q4M_INPLACE_GAMMA=1"

  local save_shots="$Q4M_WORK/smoke-save/shot-metal/baseoq4/screenshots"
  [[ -d "$save_shots" ]] || save_shots="$Q4M_WORK/smoke-save/shot-metal/q4base/screenshots"
  local save_fb_shots="$Q4M_WORK/smoke-save/shot-gamma-fb/baseoq4/screenshots"
  [[ -d "$save_fb_shots" ]] || save_fb_shots="$Q4M_WORK/smoke-save/shot-gamma-fb/q4base/screenshots"
  local save_msaa4_shots="$Q4M_WORK/smoke-save/shot-msaa4/baseoq4/screenshots"
  [[ -d "$save_msaa4_shots" ]] || save_msaa4_shots="$Q4M_WORK/smoke-save/shot-msaa4/q4base/screenshots"
  local f
  local -a expected_shots=(
    q4m_mainmenu.png
    q4m_console.png
    q4m_gui.png
    q4m_copy.png
    q4m_copy_crop.png
    q4m_scene0.png
    q4m_scaled.png
    q4m_scene0_nospec.png
    q4m_scene0_noshadow.png
    q4m_scene1.png
    q4m_scene2.png
    q4m_scene3.png
    q4m_scene3_noshadow.png
    q4m_scene4.png
    q4m_scene4_nofog.png
    q4m_scene4_noblend.png
    q4m_scene5.png
    q4m_scene5_nosubview.png
    q4m_scene6.png
    q4m_scene6_nosoft.png
    q4m_scene6_crop.png
    q4m_scene6_crop_nosoft.png
    q4m_scene7.png
    q4m_scene8.png
    q4m_scene8_nohaze.png
    q4m_scene9.png
    q4m_scene10.png
    q4m_scene10_outline.png
    q4m_scene10_rimlight.png
    q4m_scene10_skipvis.png
    q4m_gamma08.png
    q4m_gamma10.png
    q4m_gamma14.png
  )
  local -a expected_fb_shots=(
    q4m_gamma08_fb.png
    q4m_gamma10_fb.png
    q4m_gamma14_fb.png
  )
  local -a expected_msaa4_shots=(
    q4m_msaa4_scene6.png
    q4m_msaa4_scene7.png
    q4m_msaa4_scene8.png
    q4m_msaa4_scaled.png
  )
  for f in "${expected_shots[@]}"; do
    [[ -s "$save_shots/$f" ]] || die "shot: missing screenshot $save_shots/$f"
    cp "$save_shots/$f" "$Q4M_SHOTS/$f"
  done
  for f in "${expected_fb_shots[@]}"; do
    [[ -s "$save_fb_shots/$f" ]] || die "shot: missing fallback gamma screenshot $save_fb_shots/$f"
    cp "$save_fb_shots/$f" "$Q4M_SHOTS/$f"
  done
  for f in "${expected_msaa4_shots[@]}"; do
    [[ -s "$save_msaa4_shots/$f" ]] || die "shot: missing MSAA 4x screenshot $save_msaa4_shots/$f"
    cp "$save_msaa4_shots/$f" "$Q4M_SHOTS/$f"
  done

  local log="$Q4M_LOGS/shot-metal.log"
  if [[ "$Q4M_BACKEND" != null ]]; then
    grep -Eq '^q4m: shutdown .* pso_after_frame1=0 .* presenter_threads=0$' "$log" \
      || die "shot: expected pso_after_frame1=0 and presenter_threads=0 in $log"
    if grep -qiE 'Metal Validation|AGXMetal.*Error|MTLDebug.*failed|validation failed' "$log"; then
      say "FAIL shot: Metal validation error in $log:"
      grep -iE 'Metal Validation|AGXMetal.*Error|MTLDebug.*failed|validation failed' "$log" | head -n 20
      exit 1
    fi

    for f in "$log" "$Q4M_LOGS/shot-msaa4.log"; do
      grep -Eq ' mfx=[1-9]' "$f" || die "shot: MetalFX did not run in $f"
      if grep -Eq 'GPU timer self-test failed|pso_after_frame1=[1-9]|Metal Validation|MTLDebug.*failed' "$f"; then
        die "shot: GPU validation failed in $f"
      fi
    done
    "$pngcheck" "$Q4M_SHOTS/q4m_scaled.png" --nonblank --min-unique 24 --region-frac 0.30,0.35,0.70,0.65 --min-mean 30 --diff-from "$Q4M_SHOTS/q4m_scene6.png" --min-corr 0.90
    "$pngcheck" "$Q4M_SHOTS/q4m_msaa4_scaled.png" --nonblank --min-unique 24 --diff-from "$Q4M_SHOTS/q4m_msaa4_scene8.png" --min-corr 0.90
    say "shot: verifying q4m_mainmenu.png"
    "$pngcheck" "$Q4M_SHOTS/q4m_mainmenu.png" --nonblank --min-unique 8

    say "shot: verifying q4m_console.png (overall + console glyph band)"
    "$pngcheck" "$Q4M_SHOTS/q4m_console.png" --nonblank --min-unique 8 \
      --diff-from "$Q4M_SHOTS/q4m_mainmenu.png" --min-diff-frac 0.02
    "$pngcheck" "$Q4M_SHOTS/q4m_console.png" \
      --region-frac 0.0,0.0,1.0,0.5 --nonblank --min-stddev 5 --min-unique 4

    say "shot: verifying q4m_gui.png (overall + BC1/BC3 texel quads within +/-2)"
    "$pngcheck" "$Q4M_SHOTS/q4m_gui.png" --nonblank --min-unique 8
    "$pngcheck" "$Q4M_SHOTS/q4m_gui.png" \
      --region-frac 0.28,0.32,0.45,0.62 --expect-rgb 247,65,33 --tol 2
    "$pngcheck" "$Q4M_SHOTS/q4m_gui.png" \
      --region-frac 0.55,0.32,0.72,0.62 --expect-rgb 33,195,247 --tol 2

    say "shot: verifying q4m_copy.png (CopyRender BGRA8 blit + mid-frame readback)"
    "$pngcheck" "$Q4M_SHOTS/q4m_copy.png" \
      --region-frac 0.10,0.10,0.90,0.40 --expect-rgb 247,65,33 --tol 2
    "$pngcheck" "$Q4M_SHOTS/q4m_copy.png" \
      --region-frac 0.10,0.60,0.90,0.90 --expect-rgb 33,195,247 --tol 2

    say "shot: verifying q4m_copy_crop.png (cropped (x,y) CropRenderSize blit)"
    "$pngcheck" "$Q4M_SHOTS/q4m_copy_crop.png" \
      --region-frac 0.10,0.10,0.90,0.90 --expect-rgb 247,65,33 --tol 2

    say "shot: verifying q4m_scene0.png vs q4m_scene0_nospec.png vs q4m_scene0_noshadow.png (shadows + lit neighbour + specular)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene0.png" --nonblank --min-unique 16
    "$pngcheck" "$Q4M_SHOTS/q4m_scene0.png" \
      --region-frac 0.08,0.38,0.24,0.68 --max-mean 30
    "$pngcheck" "$Q4M_SHOTS/q4m_scene0.png" \
      --region-frac 0.56,0.38,0.74,0.68 --min-mean 75
    "$pngcheck" "$Q4M_SHOTS/q4m_scene0.png" \
      --region-frac 0.52,0.42,0.62,0.56 --min-mean 160 \
      --diff-from "$Q4M_SHOTS/q4m_scene0_nospec.png" --min-diff-frac 0.50
    "$pngcheck" "$Q4M_SHOTS/q4m_scene0_nospec.png" \
      --region-frac 0.52,0.42,0.62,0.56 --max-mean 135
    "$pngcheck" "$Q4M_SHOTS/q4m_scene0_noshadow.png" \
      --region-frac 0.08,0.38,0.24,0.68 --min-mean 40 \
      --diff-from "$Q4M_SHOTS/q4m_scene0.png" --min-diff-frac 0.50

    say "shot: verifying q4m_scene1.png (multi-light + projected + decal)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene1.png" --nonblank --min-unique 24 \
      --diff-from "$Q4M_SHOTS/q4m_scene0.png" --min-diff-frac 0.15

    say "shot: verifying q4m_scene2.png (skybox + alpha-test + additive)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene2.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene0.png" --min-diff-frac 0.15

    say "shot: verifying q4m_scene3.png vs q4m_scene3_noshadow.png (Z-fail inside shadow volume + depth clamp)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene3.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene0.png" --min-diff-frac 0.15
    "$pngcheck" "$Q4M_SHOTS/q4m_scene3_noshadow.png" --nonblank \
      --diff-from "$Q4M_SHOTS/q4m_scene3.png" --min-diff-frac 0.15

    say "shot: verifying q4m_scene4.png (fog distance gradient + blend light ablation)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene4.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene4_nofog.png" --min-diff-frac 0.20
    "$pngcheck" "$Q4M_SHOTS/q4m_scene4.png" \
      --region-frac 0.25,0.56,0.75,0.92 --luma-gradient up --min-gradient-delta 15
    "$pngcheck" "$Q4M_SHOTS/q4m_scene4.png" \
      --diff-from "$Q4M_SHOTS/q4m_scene4_noblend.png" --min-diff-frac 0.01

    say "shot: verifying q4m_scene5.png (symmetric direct mirror subview + oblique clip)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene5.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene5_nosubview.png" --min-diff-frac 0.10
    "$pngcheck" "$Q4M_SHOTS/q4m_scene5.png" \
      --region-frac 0.25,0.20,0.75,0.80 --nonblank --mirror-sym-corr 0.85 --mirror-sym-max-mae 20

    say "shot: verifying q4m_scene6.png (BSE soft particles + beam + depth fade)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene6.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene6_nosoft.png" --min-diff-frac 0.005
    "$pngcheck" "$Q4M_SHOTS/q4m_scene6.png" \
      --region-frac 0.30,0.35,0.70,0.65 --nonblank --min-mean 30
    "$pngcheck" "$Q4M_SHOTS/q4m_scene6.png" \
      --region-frac 0.20,0.12,0.80,0.38 --nonblank --min-mean 20

    say "shot: verifying q4m_scene6_crop.png (cropped-viewport Depth32Float_Stencil8 blit + soft particles)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene6_crop.png" \
      --region-frac 0.15,0.15,0.85,0.85 --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene6_crop_nosoft.png" --min-diff-frac 0.005

    say "shot: verifying q4m_scene7.png (remote camera + mirrorRenderMap + _currentRender + portalSky)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene7.png" --nonblank --min-unique 24 \
      --diff-from "$Q4M_SHOTS/q4m_scene0.png" --min-diff-frac 0.15

    say "shot: verifying q4m_scene8.png vs q4m_scene8_nohaze.png (heatHaze + glass + bumpyEnv + monochrome regions)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene8.png" --nonblank --min-unique 24
    "$pngcheck" "$Q4M_SHOTS/q4m_scene8.png" \
      --region-frac 0.17,0.34,0.30,0.68 --diff-from "$Q4M_SHOTS/q4m_scene8_nohaze.png" --min-diff-frac 0.10
    "$pngcheck" "$Q4M_SHOTS/q4m_scene8.png" \
      --region-frac 0.36,0.34,0.47,0.68 --diff-from "$Q4M_SHOTS/q4m_scene8_nohaze.png" --min-diff-frac 0.10
    "$pngcheck" "$Q4M_SHOTS/q4m_scene8.png" \
      --region-frac 0.53,0.34,0.64,0.68 --diff-from "$Q4M_SHOTS/q4m_scene8_nohaze.png" --min-diff-frac 0.10
    "$pngcheck" "$Q4M_SHOTS/q4m_scene8.png" \
      --region-frac 0.70,0.34,0.83,0.68 --diff-from "$Q4M_SHOTS/q4m_scene8_nohaze.png" --min-diff-frac 0.10

    say "shot: verifying q4m_scene9.png (projected decals with gl_zero,gl_one_minus_src_color & blend add: zero opaque black box)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene9.png" --nonblank --min-unique 16
    "$pngcheck" "$Q4M_SHOTS/q4m_scene9.png" --region-frac 0.25,0.28,0.44,0.72 --min-mean 80
    "$pngcheck" "$Q4M_SHOTS/q4m_scene9.png" --region-frac 0.56,0.28,0.75,0.72 --min-mean 100

    say "shot: verifying q4m_scene10.png & q4m_scene10_outline.png vs q4m_scene10_skipvis.png (0.23 *_bright_glow opaque brightskin, weapon/eyes exclusion, outline)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --min-diff-frac 0.05
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --region-frac 0.44,0.26,0.56,0.38 --min-mean 80
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_skipvis.png" --region-frac 0.44,0.26,0.56,0.38 --max-mean 45
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --region-frac 0.44,0.46,0.56,0.54 --max-mean 45
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --region-frac 0.16,0.46,0.28,0.54 --max-mean 45
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --region-frac 0.72,0.26,0.84,0.44 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --max-mae 1.0
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --region-frac 0.72,0.58,0.84,0.74 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --max-mae 1.0
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --region-frac 0.43,0.213,0.57,0.221 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --min-diff-frac 0.25
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10.png" --region-frac 0.15,0.213,0.29,0.221 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --min-diff-frac 0.25
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_outline.png" --region-frac 0.44,0.26,0.56,0.38 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --max-mae 1.0
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_outline.png" --region-frac 0.16,0.26,0.28,0.38 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --max-mae 1.0
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_outline.png" --region-frac 0.43,0.213,0.57,0.221 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --min-diff-frac 0.25
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_outline.png" --region-frac 0.15,0.213,0.29,0.221 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --min-diff-frac 0.25
    say "shot: verifying q4m_scene10_rimlight.png vs q4m_scene10_skipvis.png (rimlight on armor, weapon excluded)"
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_rimlight.png" --nonblank --min-unique 16
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_rimlight.png" --region-frac 0.30,0.26,0.36,0.74 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --min-diff-frac 0.15
    "$pngcheck" "$Q4M_SHOTS/q4m_scene10_rimlight.png" --region-frac 0.64,0.26,0.84,0.44 \
      --diff-from "$Q4M_SHOTS/q4m_scene10_skipvis.png" --max-mae 1.0
    python3 - "$pngcheck" "$Q4M_SHOTS" <<'PY'
import re, subprocess, sys
pngcheck, d = sys.argv[1], sys.argv[2]
def probe(name, region):
    out = subprocess.check_output([pngcheck, f"{d}/{name}", "--region-frac", region], text=True)
    m = re.search(r"mean=([0-9.]+)\s+mean_rgb=\(([0-9.]+),([0-9.]+),([0-9.]+)\)", out)
    if not m:
        sys.exit(f"missing mean/rgb in pngcheck output for {name} {region}: {out}")
    return tuple(float(x) for x in m.groups())
armor_m, armor_r, armor_g, armor_b = probe("q4m_scene10.png", "0.44,0.26,0.56,0.38")
seam_m, seam_r, seam_g, seam_b = probe("q4m_scene10.png", "0.44,0.46,0.56,0.54")
glow_m, glow_r, glow_g, glow_b = probe("q4m_scene10.png", "0.16,0.26,0.28,0.38")
glow_seam_m, _, _, _ = probe("q4m_scene10.png", "0.16,0.46,0.28,0.54")
glow_skip_m, glow_skip_r, glow_skip_g, glow_skip_b = probe("q4m_scene10_skipvis.png", "0.16,0.26,0.28,0.38")
wep_m, wep_r, wep_g, wep_b = probe("q4m_scene10.png", "0.72,0.26,0.84,0.44")
print(f"[q4-metal] scene10: armor=({armor_r:.1f},{armor_g:.1f},{armor_b:.1f},m={armor_m:.1f}) seam=m={seam_m:.1f} glow=({glow_r:.1f},{glow_g:.1f},{glow_b:.1f}) glow_seam=m={glow_seam_m:.1f} glow_skip=({glow_skip_r:.1f},{glow_skip_g:.1f},{glow_skip_b:.1f}) weapon=({wep_r:.1f},{wep_g:.1f},{wep_b:.1f})")
if armor_m - seam_m < 65.0 or seam_m > 45.0:
    sys.exit(f"scene10 diffuse seam contrast too low: armor={armor_m:.1f} seam={seam_m:.1f}")
if armor_g < 195.0 or armor_g < armor_r + 120.0 or armor_g < armor_b + 100.0:
    sys.exit(f"scene10 diffuse armor not vivid full-bright green: ({armor_r:.1f},{armor_g:.1f},{armor_b:.1f})")
if glow_skip_g < glow_skip_b + 35.0:
    sys.exit(f"scene10 skipvis 59/255 *_bright_glow not green: ({glow_skip_r:.1f},{glow_skip_g:.1f},{glow_skip_b:.1f})")
if glow_b < 195.0 or glow_b < glow_g + 35.0 or glow_r > 45.0 or glow_seam_m > 45.0:
    sys.exit(f"scene10 59/255 *_bright_glow did not hit vivid opaque cyan with dark seams: ({glow_r:.1f},{glow_g:.1f},{glow_b:.1f}) seam={glow_seam_m:.1f}")
if abs(wep_r - wep_g) > 10.0 or abs(wep_r - wep_b) > 10.0 or wep_m > 45.0:
    sys.exit(f"scene10 weapon surface was tinted: ({wep_r:.1f},{wep_g:.1f},{wep_b:.1f},m={wep_m:.1f})")
PY

    say "shot: verifying r_gamma 0.8/1.0/1.4 monotonic luminance (in-place tile + fallback)"
    python3 - "$pngcheck" "$Q4M_SHOTS" <<'PY'
import re, subprocess, sys
pngcheck, d = sys.argv[1], sys.argv[2]
def mean_luma(name):
    out = subprocess.check_output([pngcheck, f"{d}/{name}", "--nonblank"], text=True)
    m = re.search(r"mean=([0-9.]+)", out)
    if not m:
        sys.exit(f"missing mean= in pngcheck output for {name}: {out}")
    return float(m.group(1))
for suffix in ("", "_fb"):
    m08 = mean_luma(f"q4m_gamma08{suffix}.png")
    m10 = mean_luma(f"q4m_gamma10{suffix}.png")
    m14 = mean_luma(f"q4m_gamma14{suffix}.png")
    print(f"[q4-metal] gamma{suffix or '_tile'}: 0.8={m08:.2f} 1.0={m10:.2f} 1.4={m14:.2f}")
    if not (m08 + 1.0 < m10 and m10 + 1.0 < m14):
        sys.exit(f"non-monotonic gamma{suffix}: 0.8={m08:.2f} 1.0={m10:.2f} 1.4={m14:.2f}")
PY
    "$pngcheck" "$Q4M_SHOTS/q4m_gamma08.png" --diff-from "$Q4M_SHOTS/q4m_gamma08_fb.png" --max-mae 1.5 --min-psnr 42
    "$pngcheck" "$Q4M_SHOTS/q4m_gamma14.png" --diff-from "$Q4M_SHOTS/q4m_gamma14_fb.png" --max-mae 1.5 --min-psnr 42

    say "shot: verifying MSAA 4x scenes 6..8 against 1x parity (store/resolve liveness)"
    grep -Eq '^q4m: shutdown .* pso_after_frame1=0 .* presenter_threads=0$' "$Q4M_LOGS/shot-msaa4.log" \
      || die "shot[msaa4]: expected clean shutdown with pso_after_frame1=0 and presenter_threads=0"
    "$pngcheck" "$Q4M_SHOTS/q4m_msaa4_scene6.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene6.png" --min-corr 0.90 --max-mae 12
    "$pngcheck" "$Q4M_SHOTS/q4m_msaa4_scene7.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene7.png" --min-corr 0.90 --max-mae 12
    "$pngcheck" "$Q4M_SHOTS/q4m_msaa4_scene8.png" --nonblank --min-unique 16 \
      --diff-from "$Q4M_SHOTS/q4m_scene8.png" --min-corr 0.90 --max-mae 12
  else
    local shot_stats fb_stats shot_tile fb_cnt
    shot_stats="$(grep -E '^q4m-null: frames=' "$log" || true)"
    [[ -n "$shot_stats" ]] || die "shot[null]: no q4m-null stats lines found"
    q4m_check_stats "shot[null]" "$shot_stats" errors prog_skip unknown_blends
    local shot_pvis
    shot_pvis="$(print -r -- "$shot_stats" | awk '{ for(i=1;i<=NF;i++) if($i~/^player_vis=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    (( shot_pvis > 0 )) || die "shot[null]: expected player_vis>0 in q4m-null stats, got $shot_pvis"
    shot_tile="$(print -r -- "$shot_stats" | awk '{ for(i=1;i<=NF;i++) if($i~/^gamma_tile=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    (( shot_tile > 0 )) || die "shot[null]: expected gamma_tile>0 on Q4M_INPLACE_GAMMA=1 run, got $shot_tile"

    fb_stats="$(grep -E '^q4m-null: frames=' "$Q4M_LOGS/shot-gamma-fb.log" || true)"
    [[ -n "$fb_stats" ]] || die "shot[null]: no q4m-null stats lines found in shot-gamma-fb.log"
    q4m_check_stats "shot[null]" "$fb_stats" errors
    fb_cnt="$(print -r -- "$fb_stats" | awk '{ for(i=1;i<=NF;i++) if($i~/^gamma_fb=/) { split($i,a,"="); s+=a[2] } } END { print s+0 }')"
    (( fb_cnt > 0 )) || die "shot[null]: expected gamma_fb>0 on Q4M_INPLACE_GAMMA=0 run, got $fb_cnt"
    local msaa4_stats
    msaa4_stats="$(grep -E '^q4m-null: frames=' "$Q4M_LOGS/shot-msaa4.log" || true)"
    [[ -n "$msaa4_stats" ]] || die "shot[null]: no q4m-null stats lines found in shot-msaa4.log"
    q4m_check_stats "shot[null]" "$msaa4_stats" errors
    say "shot[null]: verified $(( ${#expected_shots} + ${#expected_fb_shots} + ${#expected_msaa4_shots} )) PNG files emitted (gamma_tile=$shot_tile, gamma_fb=$fb_cnt, msaa4=3, prog_skip=0, errors=0)"
  fi

  if [[ -s "$keylog_file" ]]; then
    zsh "$ROOT/scripts/check-q4m-shaders.zsh" --keys-only "$keylog_file" \
      || die "shot: keylog validation failed on $keylog_file"
  fi
  if [[ -s "$keylog_fb" ]]; then
    zsh "$ROOT/scripts/check-q4m-shaders.zsh" --keys-only "$keylog_fb" \
      || die "shot: fallback gamma keylog validation failed on $keylog_fb"
  fi
  if [[ -s "$keylog_msaa4" ]]; then
    zsh "$ROOT/scripts/check-q4m-shaders.zsh" --keys-only "$keylog_msaa4" \
      || die "shot: MSAA 4x keylog validation failed on $keylog_msaa4"
  fi
  say "shot ok: $Q4M_SHOTS ($(( ${#expected_shots} + ${#expected_fb_shots} + ${#expected_msaa4_shots} )) PNGs)"
}

cmd_arbscan() {
  local scanner="$Q4M_OVERLAY_DIR/tools/q4m_arbscan.py"
  local sig_h="$Q4M_SRC/src/renderer/Vulkan/vk_MaterialSourceSignatures.h"
  [[ -f "$scanner" ]] || die "missing $scanner"

  if (( $# == 0 )) || [[ "$1" == "--test" ]]; then
    [[ -f "$Q4M_FIXTURE/q4base/zz_q4mfixture.pk4" ]] || cmd_fixture
    say "arbscan: running self-test"
    python3 "$scanner" --self-test --programs-cpp "$Q4M_OVERLAY_DIR/q4m_programs.cpp" --signatures-h "$sig_h"
    say "arbscan: scanning fixture ($Q4M_FIXTURE/q4base)"
    python3 "$scanner" "$Q4M_FIXTURE/q4base" --programs-cpp "$Q4M_OVERLAY_DIR/q4m_programs.cpp" --signatures-h "$sig_h" --fail-uncovered
    if [[ -d "$Q4M_SRC/content/baseoq4/pak0" ]]; then
      say "arbscan: scanning openQ4 pak0 ($Q4M_SRC/content/baseoq4/pak0)"
      python3 "$scanner" "$Q4M_SRC/content/baseoq4/pak0" --programs-cpp "$Q4M_OVERLAY_DIR/q4m_programs.cpp" --signatures-h "$sig_h" --fail-uncovered
    fi
    say "arbscan ok (fixture + self-test + openQ4 pak0)"
    return 0
  fi

  python3 "$scanner" --programs-cpp "$Q4M_OVERLAY_DIR/q4m_programs.cpp" --signatures-h "$sig_h" "$@"
}

cmd_status() {
  local head_sha="missing"
  [[ -d "$Q4M_SRC/.git" ]] && head_sha="$(GIT_NO_LAZY_FETCH=1 git -C "$Q4M_SRC" rev-parse HEAD 2>/dev/null || echo error)"
  print -r -- "platform=$Q4M_PLATFORM"
  print -r -- "work=$Q4M_WORK"
  print -r -- "src_head=$head_sha"
  print -r -- "pinned_commit=$OPENQ4_COMMIT"
  print -r -- "overlay_stamp=$(cat "$Q4M_SRC/src/renderer/Metal/.q4m-overlay-stamp" 2>/dev/null || echo missing)"
  print -r -- "deps_ready=$([[ -f "$Q4M_DEPS/.stamp" ]] && echo yes || echo no)"
  print -r -- "client_ready=$([[ -x "$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}" ]] && echo yes || echo no)"
  print -r -- "module_ready=$([[ -f "$Q4M_BUILD/renderer-mtl_${Q4M_ARCH_TAG}.${Q4M_MOD_EXT}" ]] && echo yes || echo no)"
  print -r -- "fixture_ready=$([[ -f "$Q4M_FIXTURE/q4base/autoexec_q4m.cfg" ]] && echo yes || echo no)"
}

cmd_logs() {
  mkdir -p "$Q4M_LOGS"
  local -a files=("$Q4M_LOGS"/*.log(N))
  if (( $#files == 0 )); then
    say "no logs in $Q4M_LOGS"
    return 0
  fi
  tail -n 50 "${files[@]}"
}

q4m_kv_get() { [[ -f "$1" ]] && sed -n "s/^$2=//p" "$1" | tail -1 || true; }
q4m_kv_set() {
  local file=$1 key=$2 val=$3
  mkdir -p "${file:h}"
  { [[ ! -f "$file" ]] || grep -v "^$key=" "$file" || true; [[ -z "$val" ]] || print -r -- "$key=$val"; } >"$file.new"
  mv -f "$file.new" "$file"
}
q4m_conf_get() { q4m_kv_get "$Q4M_SOURCE_CONF" "$1"; }
q4m_conf_set() { q4m_kv_set "$Q4M_SOURCE_CONF" "$1" "$2"; }

q4m_tree_bytes() {
  local -a sizes; local -i sum=0; local s
  [[ -d "$1" ]] || { print 0; return 0; }
  if (( $+builtins[zstat] )); then
    zstat -A sizes +size -- "$1"/**/*(.DN) 2>/dev/null || true
    for s in $sizes; do sum+=s; done
    print -r -- $sum
  else
    du -sk "$1" 2>/dev/null | awk '{ print $1 * 1024 }' || print 0
  fi
}

q4m_copy_in() {
  if [[ "$UNAME_S" == Darwin ]]; then
    cp -c "$1" "$2" 2>/dev/null || cp "$1" "$2"
  else
    cp --reflink=auto "$1" "$2"
  fi
}

typeset -ga Q4M_COMPETITIVE_CVARS=(
  cl_player_brightskin_enemy
  cl_player_brightskin_enemy_color
  cl_player_outline_enemy
  cl_player_outline_width
  cl_player_rimlight_enemy
  cl_player_visibility_enemy_color
  g_forceModel
  g_forceStroggModel
  g_forceMarineModel
  g_simpleItems
  r_forceAmbient
  g_skipPlayerShadowsMP
  g_skipItemShadowsMP
  g_hitFeedback
  hud_hitSound
  hud_hitMarker
  hud_crosshairHitFlash
  hud_damageNumbers
  hud_showSpeed
  hud_itemTimers
  ui_hudLayout
  si_itemTimers
  si_fps
  g_matchProfile
)

q4m_is_competitive_cvar() {
  local low="${(L)1}" k
  for k in "${Q4M_COMPETITIVE_CVARS[@]}"; do
    [[ "$low" == "${(L)k}" ]] && return 0
  done
  return 1
}

q4m_is_managed_preset_exec_line() {
  local trim="${1##[[:space:]]##}"
  trim="${trim%%[[:space:]]##}"
  [[ "${(L)trim}" == (exec[[:space:]]##q4m_competitive.cfg|exec[[:space:]]##\"q4m_competitive.cfg\") ]]
}

q4m_has_managed_preset_hook() {
  local autoexec=$1 line
  [[ -f "$autoexec" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    if [[ "$line" == "// BEGIN q4-metal managed competitive preset" ]] || q4m_is_managed_preset_exec_line "$line"; then
      return 0
    fi
  done <"$autoexec"
  return 1
}

q4m_strip_managed_preset_hook() {
  local cfg_dir="$Q4M_HOME/baseoq4"
  local autoexec="$cfg_dir/autoexec.cfg"
  [[ -f "$autoexec" ]] || return 0
  local -a kept=()
  local line trim skip=0 has_user=0 changed=0

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    if [[ "$line" == "// BEGIN q4-metal managed competitive preset" ]]; then
      skip=1
      changed=1
      continue
    fi
    if (( skip )); then
      if [[ "$line" == "// END q4-metal managed competitive preset" ]]; then
        skip=0
      fi
      continue
    fi
    if q4m_is_managed_preset_exec_line "$line"; then
      changed=1
      continue
    fi
    kept+=("$line")
    trim="${line##[[:space:]]##}"
    trim="${trim%%[[:space:]]##}"
    [[ -n "$trim" ]] && has_user=1
  done <"$autoexec"

  (( changed )) || return 0
  if (( ! has_user )); then
    rm -f "$autoexec"
    return 0
  fi

  {
    for line in "${kept[@]}"; do
      print -r -- "$line"
    done
  } >"$autoexec.new"
  mv -f "$autoexec.new" "$autoexec"
}

q4m_cleanup_legacy_preset() {
  local cfg_dir="$Q4M_HOME/baseoq4"
  local comp_cfg="$cfg_dir/q4m_competitive.cfg"
  local autoexec="$cfg_dir/autoexec.cfg"
  local openq4_cfg="$cfg_dir/openQ4Config.cfg"
  local backup_cfg="$Q4M_WORK/preset-backup.cfg"
  local had_comp=0 had_hook=0 had_backup=0 had_comp_pref=0 had_any_preset_pref=0
  local saved_preset="" line trim cmd rest cvar

  [[ -f "$comp_cfg" ]] && had_comp=1
  [[ -f "$backup_cfg" ]] && had_backup=1
  q4m_has_managed_preset_hook "$autoexec" && had_hook=1
  if [[ -f "$Q4M_PREFS_CONF" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      if [[ "$line" == preset=* ]]; then
        had_any_preset_pref=1
        saved_preset="${line#preset=}"
      fi
    done <"$Q4M_PREFS_CONF"
    [[ "$saved_preset" == competitive ]] && had_comp_pref=1
  fi

  if (( ! had_comp && ! had_hook && ! had_backup && ! had_any_preset_pref )); then
    return 0
  fi

  if (( had_comp || had_hook || had_backup || had_comp_pref )); then
    q4m_client_running && return 0
    rm -f "$comp_cfg"
    q4m_strip_managed_preset_hook
    if [[ -f "$openq4_cfg" ]]; then
      {
        while IFS= read -r line || [[ -n "$line" ]]; do
          line="${line%$'\r'}"
          trim="${line##[[:space:]]##}"
          cmd="${(L)${trim%%[[:space:]]*}}"
          if [[ "$cmd" == (set|seta|sets|setu) ]]; then
            rest="${trim#*[[:space:]]}"
            rest="${rest##[[:space:]]##}"
            cvar="${rest%%[[:space:]]*}"
            cvar="${cvar#\"}"
            cvar="${cvar%\"}"
            if q4m_is_competitive_cvar "$cvar"; then
              continue
            fi
          fi
          print -r -- "$line"
        done <"$openq4_cfg"
        if [[ -s "$backup_cfg" ]]; then
          cat "$backup_cfg"
        fi
      } >"$openq4_cfg.new"
      mv -f "$openq4_cfg.new" "$openq4_cfg"
    fi
    rm -f "$backup_cfg"
  fi

  if (( had_any_preset_pref )); then
    q4m_kv_set "$Q4M_PREFS_CONF" preset ""
  fi
}

q4m_pref_default() {
  case "$1" in
    metal_hud)     print -r -- 0 ;;
    fps)           print -r -- 240 ;;
    skip_launcher) print -r -- 0 ;;
    debug_logging) print -r -- 0 ;;
    *)             return 1 ;;
  esac
}

q4m_pref_valid() {
  case "$1" in
    metal_hud|skip_launcher|debug_logging) [[ "$2" == (0|1) ]] ;;
    fps)                                   [[ "$2" == (config|125|240|uncapped) ]] ;;
    *)                                     return 1 ;;
  esac
}

q4m_pref_get() {
  local key=$1 val
  q4m_pref_default "$key" >/dev/null || die "unknown preference key: $key (expected metal_hud, fps, skip_launcher, or debug_logging)"
  val="$(q4m_kv_get "$Q4M_PREFS_CONF" "$key")"
  if [[ -n "$val" ]] && q4m_pref_valid "$key" "$val"; then
    print -r -- "$val"
  else
    q4m_pref_default "$key"
  fi
}

cmd_prefs() {
  q4m_cleanup_legacy_preset
  local sub=${1:-get} arg k v
  local -a keys=() vals=()
  local -i i
  shift 2>/dev/null || true
  case "$sub" in
    get)
      if (( $# == 0 )); then
        print -r -- "metal_hud=$(q4m_pref_get metal_hud)"
        print -r -- "fps=$(q4m_pref_get fps)"
        print -r -- "skip_launcher=$(q4m_pref_get skip_launcher)"
        print -r -- "debug_logging=$(q4m_pref_get debug_logging)"
      elif (( $# == 1 )); then
        q4m_pref_get "$1"
      else
        die "usage: q4-metal.zsh prefs [get [key] | set key=val ...]"
      fi ;;
    set)
      (( $# >= 1 )) || die "usage: q4-metal.zsh prefs set key=val ..."
      if (( $# == 2 )) && [[ "$1" != *=* ]]; then
        keys=("$1"); vals=("$2")
      else
        for arg in "$@"; do
          [[ "$arg" == *=* ]] || die "usage: q4-metal.zsh prefs set key=val ..."
          keys+=("${arg%%=*}")
          vals+=("${arg#*=}")
        done
      fi
      for (( i = 1; i <= $#keys; i++ )); do
        k=$keys[i]; v=$vals[i]
        q4m_pref_default "$k" >/dev/null || die "unknown preference key: $k (expected metal_hud, fps, skip_launcher, or debug_logging)"
        q4m_pref_valid "$k" "$v" || die "invalid value '$v' for preference $k"
      done
      for (( i = 1; i <= $#keys; i++ )); do
        q4m_kv_set "$Q4M_PREFS_CONF" "$keys[i]" "$vals[i]"
      done ;;
    *)
      die "usage: q4-metal.zsh prefs [get [key] | set key=val ...]" ;;
  esac
}

q4m_client_running() {
  local bin="$Q4M_APP/Contents/MacOS/openQ4-client_${Q4M_ARCH_TAG}"
  [[ -n "$(ps -axww -o command= 2>/dev/null | awk -v b="$bin" 'index($0, b) == 1' || true)" ]]
}

q4m_busy_now() {
  local line step pid
  [[ -f "$Q4M_BUSY" ]] || return 0
  line="$(<"$Q4M_BUSY")"
  step="${line%% *}" pid="${line##* }"
  if [[ "$pid" == <-> ]] && kill -0 "$pid" 2>/dev/null; then
    print -r -- "$step"
  else
    rm -f "$Q4M_BUSY"
  fi
}

q4m_file_size() { [[ -f "$1" ]] && wc -c <"$1" | tr -d ' ' || print 0; }
q4m_file_mtime() {
  if (( $+builtins[zstat] )); then
    zstat +mtime -- "$1" 2>/dev/null || print 0
    return 0
  fi
  if [[ "$UNAME_S" == Darwin ]]; then
    stat -f %m -- "$1" 2>/dev/null || print 0
  else
    stat -c %Y -- "$1" 2>/dev/null || print 0
  fi
}

q4m_zip_complete() {
  local f=$1
  [[ -f "$f" ]] || return 1
  (( $(q4m_file_size "$f") >= 22 )) || return 1
  [[ "$(LC_ALL=C head -c 4 "$f" 2>/dev/null)" == $'PK\x03\x04' ]] || return 1
  [[ -n "$(LC_ALL=C tail -c 65557 "$f" 2>/dev/null | LC_ALL=C grep -a -o -F $'PK\x05\x06' || true)" ]]
}

q4m_retail_search_dirs() {
  local target=${1:-}
  Q4M_SEARCH_DIRS=()
  Q4M_SEARCH_ORIGIN=""
  [[ -n "$target" && -e "$target" ]] || return 0
  local raw="${target:A}" c sub
  if [[ -f "$raw" ]]; then
    if [[ "${(L)raw:t}" == pak001.pk4 ]]; then
      local pdir="${raw:h}"
      Q4M_SEARCH_DIRS=("$pdir")
      if [[ "${(L)pdir:t}" == q4base ]]; then
        Q4M_SEARCH_ORIGIN="${pdir:h}"
      else
        Q4M_SEARCH_ORIGIN="$pdir"
      fi
    fi
    return 0
  fi
  if [[ -d "$raw" ]]; then
    if [[ "${(L)raw:t}" == q4base ]]; then
      Q4M_SEARCH_ORIGIN="${raw:h}"
    else
      Q4M_SEARCH_ORIGIN="$raw"
    fi
    for c in "$raw"/(#i)q4base(N/); do
      Q4M_SEARCH_DIRS+=("$c")
    done
    for c in "$raw"/(#i)depot_*(N/); do
      for sub in "$c"/(#i)q4base(N/); do
        Q4M_SEARCH_DIRS+=("$sub")
      done
      Q4M_SEARCH_DIRS+=("$c")
    done
    Q4M_SEARCH_DIRS+=("$raw")
  fi
}

q4m_probe_retail_dir() {
  local target=${1:-}
  PROBE_IS=absent PROBE_CORE_FOUND=0 PROBE_CORE_VALID=0 PROBE_CORE_BYTES=0
  PROBE_LANG_OK=0 PROBE_LANG_NAME="" PROBE_HAS_TEMP=0 PROBE_MTIME=0 PROBE_ORIGIN=""
  [[ -n "$target" && -e "$target" ]] || return 0

  local -a Q4M_SEARCH_DIRS=()
  local Q4M_SEARCH_ORIGIN=""
  q4m_retail_search_dirs "$target"
  (( $#Q4M_SEARCH_DIRS > 0 )) || return 0
  PROBE_ORIGIN="$Q4M_SEARCH_ORIGIN"

  local -A seen=()
  local d f low p name
  local -i i sz mt
  for d in "${Q4M_SEARCH_DIRS[@]}"; do
    for f in "$d"/*.(#i)(part|tmp|download)(N.); do
      PROBE_HAS_TEMP=1
      break
    done
    for f in "$d"/*.(#i)pk4(N.); do
      low="${(L)f:t}"
      [[ -n "${seen[$low]:-}" ]] || seen[$low]="$f"
    done
  done

  for (( i = 1; i <= 22; i++ )); do
    printf -v name 'pak%03d.pk4' "$i"
    p="${seen[$name]:-}"
    if [[ -n "$p" ]]; then
      PROBE_CORE_FOUND=$(( PROBE_CORE_FOUND + 1 ))
      sz="$(q4m_file_size "$p")"
      mt="$(q4m_file_mtime "$p")"
      PROBE_CORE_BYTES=$(( PROBE_CORE_BYTES + sz ))
      (( mt > PROBE_MTIME )) && PROBE_MTIME=$mt
      if q4m_zip_complete "$p"; then
        PROBE_CORE_VALID=$(( PROBE_CORE_VALID + 1 ))
      fi
    fi
  done

  for low in ${(ok)seen}; do
    [[ "$low" == zpak_[a-z]##.pk4 ]] || continue
    p="${seen[$low]}"
    if q4m_zip_complete "$p"; then
      PROBE_LANG_OK=1
      PROBE_LANG_NAME="${p:t}"
      break
    fi
  done

  if (( PROBE_CORE_VALID == 22 && PROBE_LANG_OK == 1 && ! PROBE_HAS_TEMP )); then
    PROBE_IS=found
  elif (( PROBE_CORE_FOUND > 0 || PROBE_LANG_OK == 1 || PROBE_HAS_TEMP )); then
    PROBE_IS=downloading
  else
    PROBE_IS=absent
  fi
}

q4m_has_data() {
  local dir=${1:-}
  [[ -n "$dir" && -d "$dir/q4base" ]] || return 1
  local PROBE_IS PROBE_CORE_FOUND PROBE_CORE_VALID PROBE_CORE_BYTES PROBE_LANG_OK PROBE_LANG_NAME PROBE_HAS_TEMP PROBE_MTIME PROBE_ORIGIN
  q4m_probe_retail_dir "$dir"
  (( PROBE_CORE_VALID == 22 && ! PROBE_HAS_TEMP ))
}

q4m_bottle_source_label() {
  local p=${1:-} fallback=${2:-"Existing Quake 4 install"}
  case "$p" in
    *"/CrossOver/Bottles/"*)
      local rest="${p#*/CrossOver/Bottles/}"
      local name="${rest%%/*}"
      [[ -n "$name" ]] && print -r -- "CrossOver ($name)" || print -r -- "CrossOver" ;;
    *"CrossOver"*)
      print -r -- "CrossOver" ;;
    *"/Quakes on Mac/bottle"*|*"Quakes on Mac"*)
      print -r -- "Quakes on Mac bottle" ;;
    *"/QL on Mac/bottle"*|*"QL on Mac"*)
      print -r -- "QL on Mac bottle" ;;
    *"/Steam/"*)
      print -r -- "Steam (macOS)" ;;
    *)
      print -r -- "$fallback" ;;
  esac
}

q4m_resolve_steam_depot() {
  if (( Q4M_STEAM_DEPOT_EXPLICIT )); then
    print -r -- "$Q4M_STEAM_DEPOT"
    return 0
  fi
  [[ -n "${HOME:-}" ]] || { print -r -- ""; return 0; }
  local appbundle="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2210"
  local legacy="$HOME/Library/Application Support/Steam/steamapps/content/app_2210"
  local steamlib="$HOME/Library/Application Support/Steam/steamapps/common/Quake 4"
  local -a candidates=("$appbundle" "$legacy" "$steamlib")
  local cand best=""
  local -i best_rank=-1 best_score=-1 rank score
  local PROBE_IS PROBE_CORE_FOUND PROBE_CORE_VALID PROBE_CORE_BYTES PROBE_LANG_OK PROBE_LANG_NAME PROBE_HAS_TEMP PROBE_MTIME PROBE_ORIGIN
  for cand in "${candidates[@]}"; do
    [[ -d "$cand" ]] || continue
    q4m_probe_retail_dir "$cand"
    if [[ "$PROBE_IS" == found ]]; then
      rank=3; score=$PROBE_MTIME
    elif (( PROBE_CORE_VALID == 22 && ! PROBE_HAS_TEMP )); then
      rank=2; score=$PROBE_MTIME
    elif [[ "$PROBE_IS" == downloading ]]; then
      rank=1; score=$(( PROBE_CORE_VALID * 1000000 + PROBE_CORE_BYTES ))
    else
      rank=0; score=0
    fi
    if (( rank > best_rank || (rank == best_rank && score > best_score) )); then
      best="$cand"
      best_rank=$rank
      best_score=$score
    fi
  done
  if [[ -n "$best" ]]; then
    print -r -- "$best"
  elif [[ "$UNAME_S" == Darwin ]]; then
    print -r -- "$appbundle"
  else
    print -r -- "$legacy"
  fi
}

q4m_depot_state() {
  DEPOT_DIR="$(q4m_resolve_steam_depot)"
  local PROBE_IS PROBE_CORE_FOUND PROBE_CORE_VALID PROBE_CORE_BYTES PROBE_LANG_OK PROBE_LANG_NAME PROBE_HAS_TEMP PROBE_MTIME PROBE_ORIGIN
  q4m_probe_retail_dir "$DEPOT_DIR"
  DEPOT_IS="$PROBE_IS"
  DEPOT_CORE_VALID="$PROBE_CORE_VALID"
  DEPOT_LANG_OK="$PROBE_LANG_OK"
  DEPOT_HAS_TEMP="$PROBE_HAS_TEMP"
}

q4m_extra_bottles() {
  local -a roots=()
  local r
  if [[ -n "${Q4M_EXTRA_BOTTLES:-}" ]]; then
    roots=(${(s.:.)Q4M_EXTRA_BOTTLES})
  elif [[ -n "${HOME:-}" ]]; then
    roots=(
      "$HOME/Library/Application Support/CrossOver/Bottles"/*(N/)
      "$HOME/Library/Application Support/Quakes on Mac/bottle"
      "$HOME/Library/Application Support/QL on Mac/bottle"
    )
  fi
  for r in "${roots[@]}"; do
    [[ -d "$r" ]] || continue
    for cand in \
      "$r/drive_c/Program Files (x86)/Steam/steamapps/common/Quake 4" \
      "$r/drive_c/Program Files/Steam/steamapps/common/Quake 4" \
      "$r/steamapps/common/Quake 4" \
      "$r"; do
      [[ -d "$cand/q4base" ]] && { print -r -- "$cand"; break; }
    done
  done
}

q4m_steam_state() {
  local cand
  STEAM_IN_BOTTLE=1 STEAM_FOUND_DIR=""
  local checkout_q4="$STEAM_DIR/steamapps/common/Quake 4"
  if q4m_has_data "$checkout_q4"; then
    STEAM_IS=found STEAM_FOUND_DIR="$checkout_q4"
    return 0
  fi
  for cand in ${(f)"$(q4m_extra_bottles)"}; do
    [[ -n "$cand" ]] || continue
    if q4m_has_data "$cand"; then
      STEAM_IS=found STEAM_FOUND_DIR="$cand"
      return 0
    fi
  done
  STEAM_IN_BOTTLE=0
  if q4m_has_data "$Q4M_STEAM_COPY"; then
    STEAM_IS=found STEAM_FOUND_DIR="$Q4M_STEAM_COPY"
    return 0
  fi
  STEAM_IS=absent
}

q4m_steam_app_state() {
  if [[ "$UNAME_S" == Darwin ]]; then
    if [[ -n "$(ps -axww -o comm= 2>/dev/null | grep -E '(^|/)steam_osx$|/Steam\.app/Contents/MacOS/' || true)" ]]; then
      print -r -- running; return 0
    fi
    if [[ -d "/Applications/Steam.app" || -d "${HOME:-}/Applications/Steam.app" || -d "${HOME:-}/Library/Application Support/Steam/Steam.AppBundle" ]]; then
      print -r -- stopped; return 0
    fi
  fi
  print -r -- absent
}

q4m_source_dir() {
  case "$1" in
    depot)  print -r -- "$Q4M_DEPOT_COPY" ;;
    steam)  print -r -- "$Q4M_STEAM_COPY" ;;
    folder) print -r -- "$Q4M_IMPORTED" ;;
    *)      return 1 ;;
  esac
}

q4m_point_current() {
  mkdir -p "$Q4M_STORE"
  ln -sfn "${1:A}" "$Q4M_CURRENT"
}

q4m_discover_config() {
  DETECTED_CONFIG_DIR="" DETECTED_CONFIG_LABEL="" DETECTED_CONFIG_COUNT=0
  local skip_q4base="${Q4M_HOME:A}/q4base" skip_baseoq4="${Q4M_HOME:A}/baseoq4" cand cfg_dir sub
  local -a roots=() cfgs=()
  [[ -n "${DEPOT_DIR:-}" && -d "$DEPOT_DIR" ]] && roots+=("$DEPOT_DIR")
  [[ -n "${STEAM_FOUND_DIR:-}" && -d "$STEAM_FOUND_DIR" ]] && roots+=("$STEAM_FOUND_DIR")
  [[ -n "${HOME:-}" && -d "$HOME/Library/Application Support/Steam/steamapps/common/Quake 4" ]] && \
    roots+=("$HOME/Library/Application Support/Steam/steamapps/common/Quake 4")
  for cand in ${(f)"$(q4m_extra_bottles)"}; do
    [[ -n "$cand" ]] && roots+=("$cand")
  done
  for cand in "${roots[@]}"; do
    for sub in q4max q4base; do
      cfg_dir="$cand/$sub"
      [[ -d "$cfg_dir" && "${cfg_dir:A}" != "$skip_q4base" && "${cfg_dir:A}" != "$skip_baseoq4" ]] || continue
      if [[ -f "$cfg_dir/Quake4Config.cfg" || -f "$cfg_dir/autoexec.cfg" || -f "$cfg_dir/q4max.cfg" ]]; then
        cfgs=("$cfg_dir"/*.(#i)cfg(N.))
        DETECTED_CONFIG_DIR="${cfg_dir:A}"
        DETECTED_CONFIG_LABEL="$(q4m_bottle_source_label "$cand")"
        DETECTED_CONFIG_COUNT=$#cfgs
        return 0
      fi
    done
  done
}

q4m_map_q4max_model() {
  local raw="${1:-}" low="${(L)1}"
  case "$low" in
    ""|"0"|"none"|"_disabled")
      print -r -- "" ;;
    model_player_pro_strogg|pro_strogg|strogg_bright|tactical_transfer_bright|bright|strogg)
      print -r -- "model_player_tactical_transfer_bright" ;;
    model_player_pro_marine|pro_marine|marine_bright|marine_helmeted_bright|marine)
      print -r -- "model_player_marine_helmeted_bright" ;;
    model_player_*)
      print -r -- "$raw" ;;
    *)
      return 1 ;;
  esac
}

q4m_map_q4max_color() {
  local raw="${1:-}" low="${(L)1}"
  low="${low##[[:space:]]##}"
  low="${low%%[[:space:]]##}"
  Q4M_COLOR_BRIGHT=""
  Q4M_COLOR_VIS=""
  case "$low" in
    green|lime|2|2222|gggg|"0 1 0"|"0 255 0"|"0.0 1.0 0.0")
      Q4M_COLOR_BRIGHT="0.05 1 0.22"
      Q4M_COLOR_VIS="0.1 0.85 0.25" ;;
    red|1|1111|rrrr|"1 0 0"|"255 0 0"|"1.0 0.0 0.0")
      Q4M_COLOR_BRIGHT="1 0.05 0.02"
      Q4M_COLOR_VIS="1 0.12 0.05" ;;
    orange|"1 0.5 0"|"255 128 0")
      Q4M_COLOR_BRIGHT="1 0.4 0.02"
      Q4M_COLOR_VIS="1 0.45 0.05" ;;
    yellow|3|3333|yyyy|"1 1 0"|"255 255 0"|"1.0 1.0 0.0")
      Q4M_COLOR_BRIGHT="1 0.88 0.1"
      Q4M_COLOR_VIS="1 0.9 0.15" ;;
    blue|4|4444|bbbb|"0 0 1"|"0 0 255"|"0.0 0.0 1.0")
      Q4M_COLOR_BRIGHT="0.25 0.4 1"
      Q4M_COLOR_VIS="0.3 0.45 1" ;;
    cyan|5|5555|cccc|"0 1 1"|"0 255 255"|"0.0 1.0 1.0")
      Q4M_COLOR_BRIGHT="0.05 0.9 1"
      Q4M_COLOR_VIS="0.1 0.9 0.95" ;;
    magenta|pink|6|6666|mmmm|"1 0 1"|"255 0 255"|"1.0 0.0 1.0")
      Q4M_COLOR_BRIGHT="1 0.1 0.85"
      Q4M_COLOR_VIS="1 0.15 0.85" ;;
    white|7|7777|wwww|"1 1 1"|"255 255 255"|"1.0 1.0 1.0")
      Q4M_COLOR_BRIGHT="1 1 1"
      Q4M_COLOR_VIS="1 1 1" ;;
    *)
      local -a parts=(${=low})
      if (( $#parts == 3 )) && \
         [[ "$parts[1]" == [0-9]##(.[0-9]##)# && \
            "$parts[2]" == [0-9]##(.[0-9]##)# && \
            "$parts[3]" == [0-9]##(.[0-9]##)# ]]; then
        Q4M_COLOR_BRIGHT="$parts[1] $parts[2] $parts[3]"
        Q4M_COLOR_VIS="$parts[1] $parts[2] $parts[3]"
      else
        Q4M_COLOR_BRIGHT="0.05 1 0.22"
        Q4M_COLOR_VIS="0.1 0.85 0.25"
      fi ;;
  esac
}

q4m_clamp_int() {
  local raw="$1" lo=$2 hi=$3 fallback=$4
  if [[ "$raw" == (-|)<->.[0-9]## ]]; then
    raw="${raw%%.*}"
  fi
  if [[ "$raw" != (-|)<-> ]]; then
    print -r -- "$fallback"
    return 0
  fi
  local -i n=$raw
  (( n < lo )) && n=$lo
  (( n > hi )) && n=$hi
  print -r -- "$n"
}

q4m_clamp_unit_float() {
  local raw="${1:-}"
  case "$raw" in
    ""|0|0.0|0.00|false|off)
      print -r -- "0" ;;
    1|1.0|1.00|true|on)
      print -r -- "1" ;;
    0.[0-9]##)
      print -r -- "$raw" ;;
    .[0-9]##)
      print -r -- "0$raw" ;;
    -*)
      print -r -- "0" ;;
    [0-9]##(.[0-9]##)#)
      print -r -- "1" ;;
    *)
      print -r -- "1" ;;
  esac
}

q4m_cfg_is_forbidden_cvar() {
  case "${(L)1}" in
    r_renderapi|r_renderer|r_gldriver|r_opengl*|r_vk*|r_vulkan*|\
    r_usearb*|r_usenv*|r_usevertexbuffers|r_usestatecaching|r_usedepthboundstest|\
    r_useshadowvertexprogram|r_useturboshadow|r_usetwosidedstencil|r_useoptimizedshadows|\
    r_ambientscale|r_fullbright|\
    r_displayrefresh|win_*|in_dinput*|s_driver|s_libopenal|s_devicename|s_useopenal|\
    fs_basepath|fs_homepath|fs_savepath|fs_cdpath|fs_devpath|fs_game|fs_game_base|\
    fs_cachepath|fs_portable|fs_awakeningpath|fs_screenshotpath|fs_videopath|com_videofolder|\
    pb_*|cl_punkbuster|sv_punkbuster|com_machinespec|com_videoram)
      return 0 ;;
    *)
      return 1 ;;
  esac
}

q4m_map_crosshair_rgba() {
  local raw="${1:-}"
  local -a parts=(${=raw})
  if (( $#parts == 3 || $#parts == 4 )) && \
     [[ "$parts[1]" == [0-9]##(.[0-9]##)# && \
        "$parts[2]" == [0-9]##(.[0-9]##)# && \
        "$parts[3]" == [0-9]##(.[0-9]##)# ]]; then
    if (( $#parts == 3 )); then
      print -r -- "$parts[1] $parts[2] $parts[3] 1"
    elif [[ "$parts[4]" == [0-9]##(.[0-9]##)# ]]; then
      print -r -- "$parts[1] $parts[2] $parts[3] $parts[4]"
    else
      return 1
    fi
    return 0
  fi
  local Q4M_COLOR_BRIGHT="" Q4M_COLOR_VIS=""
  q4m_map_q4max_color "$raw"
  print -r -- "$Q4M_COLOR_VIS 1"
}

q4m_map_rail_tint() {
  local raw="${1:-}" low="${(L)1}"
  low="${low##[[:space:]]##}"
  low="${low%%[[:space:]]##}"
  if [[ "$low" == <-> ]] && (( low >= 1 && low <= 26 )); then
    print -r -- "$low"
    return 0
  fi
  local -a parts=(${=low})
  if (( $#parts == 3 )) && \
     [[ "$parts[1]" == [0-9]##(.[0-9]##)# && \
        "$parts[2]" == [0-9]##(.[0-9]##)# && \
        "$parts[3]" == [0-9]##(.[0-9]##)# ]]; then
    print -r -- "$parts[1] $parts[2] $parts[3]"
    return 0
  fi
  case "$low" in
    red)           print -r -- "0 1 1" ;;
    orange)        print -r -- "30 1 1" ;;
    yellow)        print -r -- "60 1 1" ;;
    green|lime)    print -r -- "120 1 1" ;;
    cyan)          print -r -- "180 1 1" ;;
    blue)          print -r -- "240 1 1" ;;
    magenta|pink)  print -r -- "300 1 1" ;;
    white)         print -r -- "0 0 1" ;;
    *)             return 1 ;;
  esac
}

q4m_split_cfg_statements() {
  local line=$1
  Q4M_CFG_STMTS=()
  if [[ "$line" != *";"* ]]; then
    Q4M_CFG_STMTS=("$line")
    return 0
  fi
  local cur="" ch prev=""
  local -i i len=${#line} in_q=0
  for (( i = 1; i <= len; i++ )); do
    ch="${line[i]}"
    if [[ "$ch" == '"' && "$prev" != '\' ]]; then
      (( in_q = ! in_q ))
      cur+="$ch"
    elif [[ "$ch" == ';' ]] && (( ! in_q )); then
      Q4M_CFG_STMTS+=("$cur")
      cur=""
    elif [[ "$ch" == '/' && "$prev" == '/' ]] && (( ! in_q )); then
      cur+="${line[i,len]}"
      break
    else
      cur+="$ch"
    fi
    prev="$ch"
  done
  [[ -n "$cur" ]] && Q4M_CFG_STMTS+=("$cur")
}

q4m_extract_cfg_value() {
  local val_part=$1
  Q4M_CFG_VAL=""
  if [[ "$val_part" == \"* ]]; then
    local inner="${val_part#\"}"
    if [[ "$inner" != *'\"'* ]]; then
      Q4M_CFG_VAL="${inner%%\"*}"
    else
      local ch prev=""
      local -i i len=${#inner}
      for (( i = 1; i <= len; i++ )); do
        ch="${inner[i]}"
        if [[ "$ch" == '"' && "$prev" != '\' ]]; then
          break
        fi
        Q4M_CFG_VAL+="$ch"
        prev="$ch"
      done
    fi
  else
    local v="${val_part%%//*}"
    Q4M_CFG_VAL="${v%%[[:space:]]##}"
  fi
}

q4m_translate_cfg_stmt() {
  local stmt=$1
  local trim cmd cmd_low rest cvar cvar_low val_part val mapped n
  local Q4M_COLOR_BRIGHT="" Q4M_COLOR_VIS="" Q4M_CFG_VAL=""

  trim="${stmt##[[:space:]]##}"
  if [[ -z "$trim" || "$trim" == //* ]]; then
    print -r -- "$stmt"
    return 0
  fi

  cmd="${trim%%[[:space:]]*}"
  cmd_low="${(L)cmd}"
  case "$cmd_low" in
    bind|unbind|unbindall|bindlist|vstr|echo)
      print -r -- "$trim"
      return 0 ;;
    set|seta|sets|setu)
      rest="${trim#"$cmd"}"
      rest="${rest##[[:space:]]##}"
      [[ -n "$rest" ]] || return 0
      cvar="${rest%%[[:space:]]*}"
      val_part="${rest#"$cvar"}"
      val_part="${val_part##[[:space:]]##}" ;;
    *)
      cvar="$cmd"
      val_part="${trim#"$cmd"}"
      val_part="${val_part##[[:space:]]##}" ;;
  esac

  cvar="${cvar#\"}"
  cvar="${cvar%\"}"
  cvar_low="${(L)cvar}"

  if q4m_cfg_is_forbidden_cvar "$cvar_low"; then
    return 0
  fi

  q4m_extract_cfg_value "$val_part"
  val="$Q4M_CFG_VAL"

  local enabled=1
  [[ "${(L)val}" == (""|0|false|off) ]] && enabled=0
  case "$cvar_low" in
    cg_simpleitems)
      n="$(q4m_clamp_int "$val" 0 5 1)"
      print -r -- "seta g_simpleItems \"$n\"" ;;
    cg_fov|fov)
      [[ -n "$val" ]] && print -r -- "seta g_fov \"$val\"" ;;
    name)
      [[ -n "$val" ]] && print -r -- "seta ui_name \"$val\"" ;;
    cg_drawgun)
      print -r -- "seta ui_showGun \"$enabled\"" ;;
    cg_enemymodel|g_enemymodel|g_forcemodel)
      if mapped="$(q4m_map_q4max_model "$val")"; then
        print -r -- "seta g_forceModel \"$mapped\""
      fi ;;
    g_forcestroggmodel)
      if mapped="$(q4m_map_q4max_model "$val")"; then
        print -r -- "seta g_forceStroggModel \"$mapped\""
      fi ;;
    g_forcemarinemodel|cg_teammodel)
      if mapped="$(q4m_map_q4max_model "$val")"; then
        print -r -- "seta g_forceMarineModel \"$mapped\""
      fi ;;
    cg_forcemodel)
      if (( ! enabled )); then
        print -r -- 'seta g_forceModel ""'
      elif [[ "${(L)val}" == (1|true|on) ]]; then
        print -r -- 'seta g_forceModel "model_player_tactical_transfer_bright"'
        print -r -- 'seta g_forceStroggModel "model_player_tactical_transfer_bright"'
        print -r -- 'seta g_forceMarineModel "model_player_marine_helmeted_bright"'
      elif mapped="$(q4m_map_q4max_model "$val")"; then
        print -r -- "seta g_forceModel \"$mapped\""
      fi ;;
    cg_brightskins|g_brightskins|r_brightskins)
      if (( ! enabled )); then
        print -r -- 'seta cl_player_brightskin_enemy "0"'
      elif [[ "$val" == 2 ]]; then
        print -r -- 'seta cl_player_brightskin_enemy "1"'
        print -r -- 'seta cl_player_outline_enemy "1"'
        print -r -- 'seta cl_player_rimlight_enemy "1"'
      else
        print -r -- 'seta cl_player_brightskin_enemy "1"'
      fi ;;
    cg_enemycolor|cg_enemycolors|g_enemycolor|cl_enemycolor)
      [[ -n "$val" ]] || return 0
      q4m_map_q4max_color "$val"
      print -r -- 'seta cl_player_brightskin_enemy "1"'
      print -r -- "seta cl_player_brightskin_enemy_color \"$Q4M_COLOR_BRIGHT\""
      print -r -- "seta cl_player_visibility_enemy_color \"$Q4M_COLOR_VIS\"" ;;
    cg_teamcolor|cg_teamcolors|g_teamcolor)
      [[ -n "$val" ]] || return 0
      q4m_map_q4max_color "$val"
      print -r -- 'seta cl_player_brightskin_team "1"'
      print -r -- "seta cl_player_brightskin_team_color \"$Q4M_COLOR_BRIGHT\""
      print -r -- "seta cl_player_visibility_team_color \"$Q4M_COLOR_VIS\"" ;;
    cg_hitsounds|cg_hitsound|s_hitsound|g_hitsounds)
      n="$(q4m_clamp_int "$val" 0 3 2)"
      print -r -- "seta hud_hitSound \"$n\"" ;;
    g_crosshairblink|cg_crosshairblink|cg_crosshairhitflash)
      print -r -- "seta hud_crosshairHitFlash \"$enabled\"" ;;
    cg_hitmarker)
      print -r -- "seta hud_hitMarker \"$enabled\"" ;;
    cg_damagenumbers)
      n="$(q4m_clamp_int "$val" 0 2 1)"
      print -r -- "seta hud_damageNumbers \"$n\"" ;;
    cg_drawspeed|ch_drawspeed|hud_speed)
      print -r -- "seta hud_showSpeed \"$enabled\"" ;;
    hud_showspectimers|cg_itemtimers)
      print -r -- "seta hud_itemTimers \"$enabled\"" ;;
    g_allowspectimers)
      n="$(q4m_clamp_int "$val" 0 2 2)"
      print -r -- "seta si_itemTimers \"$n\"" ;;
    cg_crosshairsize)
      n="$(q4m_clamp_int "$val" 16 48 32)"
      print -r -- "seta g_crosshairSize \"$n\"" ;;
    cg_crosshaircolor)
      if [[ -n "$val" ]] && mapped="$(q4m_map_crosshair_rgba "$val")"; then
        print -r -- "seta g_crosshairColor \"$mapped\""
      fi ;;
    cg_drawfps)
      n="$(q4m_clamp_int "$val" 0 2 1)"
      print -r -- "seta com_showFPS \"$n\"" ;;
    cg_lagometer)
      print -r -- "seta net_clientLagOMeter \"$enabled\"" ;;
    cg_autoswitch)
      n="$(q4m_clamp_int "$val" 0 2 2)"
      print -r -- "seta ui_autoSwitch \"$n\"" ;;
    cg_railcolor|color1)
      if [[ -n "$val" ]] && mapped="$(q4m_map_rail_tint "$val")"; then
        print -r -- "seta ui_hitscanTint \"$mapped\""
      fi ;;
    rate)
      n="$(q4m_clamp_int "$val" 16000 256000 128000)"
      print -r -- "seta net_clientMaxRate \"$n\"" ;;
    r_forceambient)
      mapped="$(q4m_clamp_unit_float "$val")"
      print -r -- "seta r_forceAmbient \"$mapped\"" ;;
    com_maxfps)
      n="$(q4m_clamp_int "$val" 0 1000 240)"
      print -r -- "seta com_maxfps \"$n\""
      Q4M_IMPORTED_MAXFPS="$n" ;;
    *)
      print -r -- "$stmt" ;;
  esac
}

q4m_translate_cfg_file() {
  local src=$1 dst=$2
  local raw stmt
  local -a Q4M_CFG_STMTS=()

  {
    while IFS= read -r raw || [[ -n "$raw" ]]; do
      raw="${raw%$'\r'}"
      q4m_split_cfg_statements "$raw"
      for stmt in "${Q4M_CFG_STMTS[@]}"; do
        q4m_translate_cfg_stmt "$stmt"
      done
    done <"$src"
  } >"$dst.new"
  mv -f "$dst.new" "$dst"
}

q4m_new_backup_dir() {
  local kind=$1 stamp backup
  local -i suffix=0
  stamp=$(date +%Y-%m-%d-%H%M%S) || die "could not date $kind backup"
  backup="$Q4M_WORK/backups/$kind-$stamp"
  mkdir -p "$Q4M_WORK/backups" || die "could not create $kind backup folder"
  until mkdir "$backup" 2>/dev/null; do
    [[ -e "$backup" || -L "$backup" ]] || die "could not create $backup"
    backup="$Q4M_WORK/backups/$kind-$stamp-$(( ++suffix ))"
  done
  print -r -- "$backup"
}

q4m_backup_config() {
  local dst="$1" backup
  local -a existing=("$dst"/*.(#i)cfg(ND-.))
  if (( $#existing )); then
    backup="$(q4m_new_backup_dir config)" || exit 1
    cp -RpH "${existing[@]}" "$backup/" || die "could not back up config to $backup"
    say "backed up existing config to $backup"
  fi
}

cmd_apply_defaults() {
  (( $# == 0 )) || die "usage: q4-metal.zsh apply-defaults"
  q4m_client_running && die "Quake 4 is running. Close the game before changing its config."
  [[ -z "$(q4m_busy_now)" ]] || die "Another operation is still running. Wait for it to finish first."
  local dst="$Q4M_HOME/baseoq4" stage file src append
  [[ ! -L "$dst" && ( ! -e "$dst" || -d "$dst" ) ]] || die "Cannot update $dst safely."
  mkdir -p "$dst" || die "Could not create config folder."
  for file in openQ4Config.cfg autoexec.cfg; do
    [[ ! -L "$dst/$file" && ( ! -e "$dst/$file" || -f "$dst/$file" ) ]] || die "Cannot replace $file safely."
  done
  q4m_backup_config "$dst"
  q4m_cleanup_legacy_preset
  stage=$(mktemp -d "$dst/.starter.XXXXXXXX") || die "Could not stage Starter Config."
  {
    cat >"$stage/defaults" <<'DEFAULTS'
seta g_fov "105"
seta g_viewKick "0"
seta ui_showGun "1"
seta ui_autoSwitch "0"
seta ui_autoSwitchDefaultMigrated "1"
seta ui_autoReload "1"
seta ui_hitscanTint "30 1 1"
seta g_crosshairSize "24"
seta g_crosshairColor "1 0 0.5 1"
seta g_crosshairCustom "0"
seta g_hitFeedback "2"
seta hud_hitMarker "1"
seta hud_hitMarkerScale "1"
seta hud_hitSound "1"
seta hud_damageNumbers "1"
seta hud_damageNumberStyle "1"
seta hud_damageNumberScale "1"
seta hud_itemTimers "1"
seta hud_crosshairNames "1"
seta hud_crosshairHitFlash "0"
seta hud_crosshairAmmo "0"
seta hud_teamLocations "1"
seta hud_scorePlums "1"
seta g_forceModel "model_player_marine"
seta g_forceStroggModel "model_player_tactical_transfer_bright"
seta r_shadows "0"
seta r_lightDetailLevel "0"
seta r_swapInterval "0"
seta r_gamma "1"
seta r_brightness "1"
seta com_maxfps "240"
seta si_fps "240"
seta g_matchProfile "competitive_q4max_240"
seta m_filter "0"
seta m_smooth "1"
seta m_yaw "0.022"
seta m_pitch "0.022"
seta m_invertLook "0"
DEFAULTS
    for file in openQ4Config.cfg autoexec.cfg; do
      src="$dst/$file"
      [[ -f "$src" || "$file" == openQ4Config.cfg ]] || continue
      [[ -f "$src" ]] || src=/dev/null
      append=0
      [[ "$file" == openQ4Config.cfg ]] && append=1
      LC_ALL=C awk -v append="$append" '
        NR == FNR { keys[tolower($2)] = 1; defaults[++n] = $0; next }
        {
          line = $0
          sub(/\r$/, "", line)
          sub(/^[ \t]+/, "", line)
          nf = split(line, f, /[ \t]+/)
          key = (nf >= 1) ? tolower(f[1]) : ""
          if (key == "seta" || key == "set" || key == "sets" || key == "setu") {
            key = (nf >= 2) ? tolower(f[2]) : ""
          }
          gsub(/^"|"$/, "", key)
          if (key != "" && (key in keys) && line !~ /;/) next
          print $0
        }
        END { if (append) for (i = 1; i <= n; i++) print defaults[i] }
      ' "$stage/defaults" "$src" >"$stage/$file" || die "Could not update $file."
    done
    for file in "$stage"/*.cfg(N); do
      cmp -s "$file" "$dst/${file:t}" || mv -f "$file" "$dst/" || die "Could not save ${file:t}."
    done
  } always {
    rm -rf "$stage"
  }
  q4m_kv_set "$Q4M_PREFS_CONF" fps 240
  q4m_kv_set "$Q4M_CONFIG_CONF" config_source ""
  q4m_kv_set "$Q4M_CONFIG_CONF" starter_config 1
  say "Applied Starter Config to $dst/openQ4Config.cfg"
}

cmd_import_config() {
  local raw=${1:-} src_dir="" src_record="" dst="$Q4M_HOME/q4base" baseoq4="$Q4M_HOME/baseoq4" openq4_cfg="$Q4M_HOME/baseoq4/openQ4Config.cfg" f low single_file=0
  local -a cfgs=() startup=() extras=()
  local Q4M_IMPORTED_MAXFPS=""
  q4m_client_running && die "Quake 4 is running and would overwrite openQ4Config.cfg on exit: stop it first"
  q4m_cleanup_legacy_preset
  if [[ -n "$raw" ]]; then
    if [[ -f "$raw" ]]; then
      [[ "${(L)raw:e}" == cfg ]] || die "config file must end in .cfg: $raw"
      single_file=1
      src_record="${raw:A}"
      src_dir="${src_record:h}"
      cfgs=("$src_record")
    elif [[ -d "$raw" ]]; then
      src_dir="${raw:A}"
      src_record="$src_dir"
      cfgs=("$src_dir"/*.(#i)cfg(N.))
      if (( $#cfgs == 0 )); then
        if [[ -d "$src_dir/q4base" ]]; then
          cfgs+=("$src_dir/q4base"/*.(#i)cfg(N.))
        fi
        if [[ -d "$src_dir/q4max" ]]; then
          cfgs+=("$src_dir/q4max"/*.(#i)cfg(N.))
        fi
        if (( $#cfgs > 0 )) && [[ -d "$src_dir/q4base" && ! -d "$src_dir/q4max" ]]; then
          src_dir="$src_dir/q4base"
          src_record="$src_dir"
        fi
      fi
    else
      die "config file or directory does not exist: $raw"
    fi
  else
    q4m_depot_state
    q4m_steam_state
    q4m_discover_config
    [[ -n "$DETECTED_CONFIG_DIR" ]] || die "no Quake 4 config found to import (pass a file or directory to import-config <path>)"
    src_dir="$DETECTED_CONFIG_DIR"
    src_record="$src_dir"
    cfgs=("$src_dir"/*.(#i)cfg(N.))
  fi
  (( $#cfgs > 0 )) || die "no .cfg files found in $src_record"
  [[ "${src_dir:A}" != "${dst:A}" && "${src_dir:A}" != "${baseoq4:A}" ]] || die "config source is already $src_dir"
  mkdir -p "$dst" "$baseoq4"
  if (( single_file )); then
    startup=("${cfgs[@]}")
  else
    for f in "${cfgs[@]}"; do
      low="${(L)f:t}"
      [[ "$low" == quake4config.cfg ]] && startup+=("$f")
    done
    for f in "${cfgs[@]}"; do
      low="${(L)f:t}"
      [[ "$low" == q4max.cfg ]] && startup+=("$f")
    done
    for f in "${cfgs[@]}"; do
      low="${(L)f:t}"
      [[ "$low" == autoexec.cfg ]] && startup+=("$f")
    done
    for f in "${cfgs[@]}"; do
      low="${(L)f:t}"
      if [[ "$low" != quake4config.cfg && "$low" != q4max.cfg && "$low" != autoexec.cfg ]]; then
        extras+=("$f")
      fi
    done
  fi
  for f in "${extras[@]}"; do
    local _unused_fps="$Q4M_IMPORTED_MAXFPS"
    q4m_translate_cfg_file "$f" "$dst/${f:t}" || die "could not translate ${f:t} from $src_record"
    Q4M_IMPORTED_MAXFPS="$_unused_fps"
  done
  if (( $#startup > 0 )); then
    local stage="$baseoq4/.q4m_import.tmp"
    {
      [[ ! -f "$openq4_cfg" ]] || cat "$openq4_cfg"
      print -r -- "// Imported and translated by Quake 4 Native"
      for f in "${startup[@]}"; do
        q4m_translate_cfg_file "$f" "$stage" || { rm -f "$stage"; die "could not translate ${f:t} from $src_record"; }
        cat "$stage"
      done
    } >"$openq4_cfg.new"
    rm -f "$stage"
    mv -f "$openq4_cfg.new" "$openq4_cfg"
  fi
  rm -f "$baseoq4/q4m_imported.cfg" "$dst/autoexec.cfg"
  if [[ -n "$Q4M_IMPORTED_MAXFPS" ]]; then
    case "$Q4M_IMPORTED_MAXFPS" in
      0)   q4m_kv_set "$Q4M_PREFS_CONF" fps uncapped ;;
      125) q4m_kv_set "$Q4M_PREFS_CONF" fps 125 ;;
      240) q4m_kv_set "$Q4M_PREFS_CONF" fps 240 ;;
      *)   q4m_kv_set "$Q4M_PREFS_CONF" fps config ;;
    esac
  fi
  q4m_kv_set "$Q4M_CONFIG_CONF" config_source "$src_record"
  q4m_kv_set "$Q4M_CONFIG_CONF" starter_config ""
  say "imported $(( $#startup + $#extras )) config file(s) from $src_record"
}

typeset -ga Q4M_MAP_PACK=(
  "map_ktonq4dm2_final.pk4|5172241|48ef07030e0c7a6d26f8833ccf7b64dadea9c38f026c9ba8cc1fa6d154dcc44f|https://db.quake4.net/q4base/map_ktonq4dm2_final.pk4"
  "map_l4dm1_2.pk4|1411178|6a06e08ec230b41510fe0732509879f8cd5cf642966f532fd2a2e29256d81d29|https://db.quake4.net/q4base/map_l4dm1_2.pk4"
  "map_l4dm2_1.pk4|3810642|286a221e5e11eb49d81c566322dd60659b78eccc62f2dc10a2f7860eaf96834a|https://db.quake4.net/q4base/map_l4dm2_1.pk4"
  "map_l4dm4.pk4|1767945|fdf5c94d2589f71bb367fb95f478a94c09e356b025fc4ab98dc375583804b65e|https://db.quake4.net/q4base/map_l4dm4.pk4"
  "map_q4aero.pk4|5891542|d09cdb0c571ccca9a5f61c5569e331e6b63240162329a6baece65863552d9cbf|https://db.quake4.net/q4base/map_q4aero.pk4"
  "map_swq4dm1_final.pk4|1009332|3117a8fe97c1e4e3612e80744e69af491d398e873d86e1cf3f68500633b9e79c|https://db.quake4.net/q4base/map_swq4dm1_final.pk4"
  "map_wvwq4dm1.pk4|2888862|5f62457e5452fea86f4bf24042befd47dceb8c31c3b1835d326be5c91cd199b7|https://www.quake4.fr/fichier/stuff/quake4/maps/map_wvwq4dm1.pk4"
)

q4m_sha256() { openssl dgst -sha256 -r <"$1" 2>/dev/null | cut -d' ' -f1; }

q4m_check_map_pk4() {
  local file=$1 scratch=$2 listing reason f magic
  local -x LC_ALL=C
  [[ -f "$file" && ! -L "$file" ]] || { print -r -- "it is not a regular file"; return 1; }
  q4m_zip_complete "$file" || { print -r -- "it is not a complete .pk4 archive"; return 1; }
  listing="$(unzip -Z -T "$file" </dev/null 2>/dev/null)" || { print -r -- "its file list cannot be read"; return 1; }
  reason="$(print -r -- "$listing" | awk '
    function fail(msg) { print msg; failed = 1; exit 1 }
    NR == 2 {
      if (match($0, /number of entries: [0-9]+/)) expected = substr($0, RSTART + 19, RLENGTH - 19) + 0
      next
    }
    NR < 3 || /^[0-9]+ files?, [0-9]+ bytes uncompressed/ { next }
    {
      if (!match($0, /^[A-Za-z?-][^ \t]*[ \t]+[0-9]+\.[0-9]+[ \t]+[A-Za-z0-9_]+[ \t]+[0-9]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[0-9]+\.[0-9]+ /)) fail("its file list has an unexpected format")
      name = substr($0, RLENGTH + 1)
      type = substr($0, 1, 1)
      if (type == "l") fail("it contains a symlink: " name)
      if (type != "-" && type != "d" && type != "?") fail("it contains a special file: " name)
      bytes += $4
      if (bytes > 1073741824) fail("it unpacks to more than 1 GB")
      if (name == "" || name ~ /[\001-\037\177]/) fail("it contains an unsafe file name")
      if (name ~ /^\// || name ~ /^[A-Za-z]:/ || index(name, "\\")) fail("it contains an unsafe path: " name)
      clean = tolower(name)
      sub(/\/$/, "", clean)
      n = split(clean, part, "/")
      for (i = 1; i <= n; i++) {
        if (part[i] == "" || part[i] == "." || part[i] == "..") fail("it contains an unsafe path: " name)
        if (part[i] ~ /\.(app|bundle|framework|kext|dylib|so|so\.[0-9.]+|dll|exe|com|bat|cmd|msi|scr|ps1|vbs|sh|bash|zsh|command|tool|pkg|dmg|jar|py|pl|rb|scpt|workflow)$/) fail("it contains an executable file: " name)
      }
      if (seen[clean]++) fail("it contains a duplicate file: " name)
      count++
    }
    END {
      if (failed) exit 1
      if (count < 1 || count > 20000 || count != expected) { print "its file list is incomplete"; exit 1 }
    }')" || { print -r -- "${reason:-its file list cannot be checked}"; return 1; }
  unzip -tqq "$file" </dev/null >/dev/null 2>&1 || { print -r -- "it failed the archive integrity check"; return 1; }
  mkdir "$scratch" || { print -r -- "it could not be unpacked for checking"; return 1; }
  unzip -qq -o "$file" -d "$scratch" </dev/null >/dev/null 2>&1 && chmod -R u+rwX "$scratch" \
    || { print -r -- "it could not be unpacked for checking"; return 1; }
  for f in "$scratch"/**/*(ND.); do
    magic=""
    sysread -s 4 magic <"$f" || [[ ! -s "$f" ]] || { print -r -- "it could not be unpacked for checking"; return 1; }
    case "$magic" in
      $'\x7fELF'|MZ*|'#!'*|$'\xca\xfe\xba\xbe'|$'\xca\xfe\xba\xbf'|$'\xfe\xed\xfa\xce'|$'\xfe\xed\xfa\xcf'|$'\xce\xfa\xed\xfe'|$'\xcf\xfa\xed\xfe')
        print -r -- "it contains an executable file: ${f#$scratch/}"; return 1 ;;
    esac
  done
}

q4m_pk4_has_map() {
  local names
  names="$(LC_ALL=C unzip -Z -1 "$1" </dev/null 2>/dev/null)" || return 1
  LC_ALL=C grep -qiE '^maps/.+\.(map|proc)$' <<<"$names"
}

q4m_retail_pk4_name() { [[ "${(L)1}" == (pak[0-9]*|zpak*|q4cmp_*|game[0-9]*).pk4 ]]; }

typeset -g Q4M_MAPS_STAGE="" Q4M_MAPS_LOCKED=0

q4m_maps_begin() {
  local step=$1 dst="$Q4M_HOME/q4base" stale
  q4m_client_running && die "Quake 4 is running. Close the game before adding maps."
  [[ ! -L "$Q4M_HOME" && ! -L "$dst" && ( ! -e "$dst" || -d "$dst" ) ]] || die "Cannot add maps to $dst safely."
  [[ -z "$(q4m_busy_now)" ]] || die "Another operation is still running. Wait for it to finish first."
  mkdir -p "$dst" "$Q4M_STORE" || die "Could not create the maps folder."
  ( setopt noclobber; print -r -- "$step $$" >"$Q4M_BUSY" ) 2>/dev/null \
    || die "Another operation is still running. Wait for it to finish first."
  Q4M_MAPS_LOCKED=1
  for stale in "$dst"/.maps.*(N/); do
    chmod -R u+rwX "$stale" 2>/dev/null || true
    rm -rf "$stale" || die "Could not prepare the maps folder."
  done
  Q4M_MAPS_STAGE="$(mktemp -d "$dst/.maps.XXXXXXXX")" || die "Could not prepare the maps folder."
  mkdir "$Q4M_MAPS_STAGE/ready" || die "Could not prepare the maps folder."
}

q4m_maps_end() {
  if [[ -n "$Q4M_MAPS_STAGE" ]]; then
    chmod -R u+rwX "$Q4M_MAPS_STAGE" 2>/dev/null || true
    rm -rf "$Q4M_MAPS_STAGE" || true
  fi
  (( ! Q4M_MAPS_LOCKED )) || rm -f "$Q4M_BUSY"
  Q4M_MAPS_STAGE="" Q4M_MAPS_LOCKED=0
}

q4m_maps_check_staged() {
  local file=$1 reason
  reason="$(q4m_check_map_pk4 "$file" "$Q4M_MAPS_STAGE/scratch")" || die "${file:t} was rejected: $reason."
  rm -rf "$Q4M_MAPS_STAGE/scratch"
}

q4m_maps_place() {
  local dst="$Q4M_HOME/q4base" file old backup=""
  local -a ready=("$Q4M_MAPS_STAGE"/ready/*(N.))
  local -aU olds=()
  for file in "${ready[@]}"; do
    olds+=("$dst"/(#i)"${file:t}"(ND))
  done
  for old in "${olds[@]}"; do
    [[ -f "$old" && ! -L "$old" ]] || die "Cannot replace ${old:t} safely."
  done
  q4m_client_running && die "Quake 4 is running. Close the game before adding maps."
  if (( $#olds )); then
    backup="$(q4m_new_backup_dir maps)" || exit 1
    mv "${olds[@]}" "$backup/" || die "Could not back up the maps being replaced."
    say "moved $#olds replaced map file(s) to $backup"
  fi
  for file in "${ready[@]}"; do
    chmod 0644 "$file" && mv -f "$file" "$dst/${file:t}" || die "Could not add ${file:t}."
  done
}

q4m_map_pack_count() {
  local entry; local -a part; local -i n=0
  for entry in "${Q4M_MAP_PACK[@]}"; do
    part=("${(@s:|:)entry}")
    [[ "$(q4m_file_size "$Q4M_HOME/q4base/$part[1]")" != "$part[2]" ]] || n+=1
  done
  print "$n"
}

cmd_install_map_pack() {
  (( $# == 0 )) || die "usage: q4-metal.zsh install-map-pack"
  local entry file dst="$Q4M_HOME/q4base"
  local -a part
  local -i added=0
  trap q4m_maps_end EXIT
  trap 'exit 143' INT TERM HUP
  q4m_maps_begin map-pack
  for entry in "${Q4M_MAP_PACK[@]}"; do
    part=("${(@s:|:)entry}")
    file="$Q4M_MAPS_STAGE/ready/$part[1]"
    [[ ! -f "$dst/$part[1]" || -L "$dst/$part[1]" || "$(q4m_sha256 "$dst/$part[1]")" != "$part[3]" ]] || continue
    say "downloading $part[1]"
    curl -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --retry 2 --connect-timeout 20 --max-time 300 \
      --max-filesize "$part[2]" -o "$file" "$part[4]" </dev/null 2>/dev/null \
      || die "$part[1] could not be downloaded. No maps were changed. Check your connection and try again."
    [[ "$(q4m_file_size "$file")" == "$part[2]" && "$(q4m_sha256 "$file")" == "$part[3]" ]] \
      || die "$part[1] does not match its expected checksum. No maps were changed."
    q4m_maps_check_staged "$file"
    added+=1
  done
  q4m_maps_place
  if (( added )); then
    say "installed $added Competitive 1v1 Map Pack map(s) into $dst"
  else
    say "the Competitive 1v1 Map Pack is already installed"
  fi
}

cmd_import_maps() {
  (( $# == 1 )) && [[ -n "$1" ]] || die "usage: q4-metal.zsh import-maps <file.pk4|folder>"
  local raw=$1 dst="$Q4M_HOME/q4base" src file single=0
  local -a sources=() skipped=()
  local -i added=0 present=0
  if [[ -d "$raw" ]]; then
    raw="${raw:A}"
    sources=("$raw"/*.(#i)pk4(N))
    (( $#sources )) || sources=("$raw"/(#i)q4base/*.(#i)pk4(N))
    (( $#sources )) || die "No .pk4 map files were found in $raw."
  elif [[ -e "$raw" || -L "$raw" ]]; then
    [[ "${(L)raw:e}" == pk4 ]] || die "Choose a .pk4 map file or a folder of .pk4 maps."
    sources=("${raw:a}")
    single=1
  else
    die "Map file or folder does not exist: $raw"
  fi
  [[ "${sources[1]:h:A}" != "${dst:A}" ]] || die "These maps are already in the Quake 4 maps folder."
  trap q4m_maps_end EXIT
  trap 'exit 143' INT TERM HUP
  q4m_maps_begin import-maps
  for src in "${sources[@]}"; do
    if q4m_retail_pk4_name "${src:t}"; then
      (( ! single )) || die "${src:t} is a game file, not a custom map."
      skipped+=("${src:t}")
      continue
    fi
    [[ -f "$src" && ! -L "$src" ]] || die "${src:t} was rejected: it is a symlink or not a regular file."
    [[ "${src:t}" == [A-Za-z0-9][A-Za-z0-9._+\(\)\ -]#.(#i)pk4 ]] \
      || die "${src:t} was rejected: rename it to use only letters, numbers, spaces, dots, dashes and underscores."
    file="$Q4M_MAPS_STAGE/ready/${src:t}"
    q4m_copy_in "$src" "$file" || die "${src:t} could not be copied."
    q4m_maps_check_staged "$file"
    if ! q4m_pk4_has_map "$file"; then
      (( ! single )) || die "${src:t} does not contain a Quake 4 map."
      skipped+=("${src:t}")
      rm -f "$file"
    elif [[ -f "$dst/${src:t}" && ! -L "$dst/${src:t}" ]] && cmp -s "$file" "$dst/${src:t}"; then
      present+=1
      rm -f "$file"
    else
      added+=1
    fi
  done
  (( added + present )) || die "No custom maps were found in $raw."
  q4m_maps_place
  (( ! $#skipped )) || say "skipped $#skipped .pk4 file(s) that are not custom maps: ${(j:, :)skipped}"
  say "imported $added map file(s) into $dst ($present already there)"
}

cmd_source() {
  q4m_cleanup_legacy_preset
  local chosen="$(q4m_conf_get source)" folder="$(q4m_conf_get folder)" busy="$(q4m_busy_now)"
  local tried="$(q4m_conf_get folder_tried)"
  local ready=0 data="" data_lang=0
  local folder_state=none folder_message="" folder_lang=0 copying=""
  local bottle_src="" in_use_path="" in_use_label="" home_cfg_present=no
  local bundle_src_dir=""
  [[ -d "$Q4M_APP/Contents/Resources/source" ]] && bundle_src_dir="$Q4M_APP/Contents/Resources/source"

  local PROBE_IS PROBE_CORE_FOUND PROBE_CORE_VALID PROBE_CORE_BYTES PROBE_LANG_OK PROBE_LANG_NAME PROBE_HAS_TEMP PROBE_MTIME PROBE_ORIGIN
  q4m_depot_state
  q4m_steam_state
  q4m_discover_config

  if q4m_has_data "$Q4M_CURRENT"; then
    ready=1
    data="${Q4M_CURRENT:A}"
    q4m_probe_retail_dir "$data"
    data_lang="$PROBE_LANG_OK"
  fi
  if [[ "$STEAM_IS" == found ]]; then
    if (( STEAM_IN_BOTTLE )); then
      bottle_src="$(q4m_bottle_source_label "$STEAM_FOUND_DIR")"
    else
      bottle_src="$(q4m_conf_get steam_source_label)"
      [[ -n "$bottle_src" ]] || bottle_src="Existing Quake 4 bottle"
    fi
  fi
  if (( ready )); then
    in_use_path="$(q4m_conf_get source_path)"
    in_use_label="$(q4m_conf_get source_label)"
    [[ -n "$in_use_path" ]] || in_use_path="$data"
    if [[ -z "$in_use_label" ]]; then
      case "$chosen" in
        depot)  in_use_label="Steam (macOS)" ;;
        steam)  in_use_label="${bottle_src:-Existing Quake 4 bottle}" ;;
        folder) in_use_label="Existing Quake 4 folder" ;;
      esac
    fi
  fi
  [[ ! -f "$Q4M_HOME/baseoq4/openQ4Config.cfg" && ! -f "$Q4M_HOME/q4base/Quake4Config.cfg" ]] || home_cfg_present=yes
  local starter_applied=0
  if [[ "$(q4m_kv_get "$Q4M_CONFIG_CONF" starter_config)" == 1 && -f "$Q4M_HOME/baseoq4/openQ4Config.cfg" ]]; then
    starter_applied=1
  fi

  [[ "$busy" != use-folder ]] || copying="$Q4M_IMPORTED.new"
  [[ "$busy" != use-steam ]] || copying="$Q4M_STEAM_COPY.new"
  [[ "$busy" != use-depot ]] || copying="$Q4M_DEPOT_COPY.new"
  if [[ "$busy" == use-folder ]]; then
    folder_state=importing
    folder="${tried:-$folder}"
  elif [[ -n "$(q4m_conf_get folder_error)" ]]; then
    folder_state=missing
    folder_message="$(q4m_conf_get folder_error)"
    folder="$tried"
  elif q4m_has_data "$Q4M_IMPORTED"; then
    folder_state=ok
    q4m_probe_retail_dir "$Q4M_IMPORTED"
    folder_lang="$PROBE_LANG_OK"
    if (( folder_lang )); then
      folder_message="22 core paks and $PROBE_LANG_NAME found."
    else
      folder_message="22 core paks found (no base language archive zpak_<lang>.pk4)."
    fi
  else
    folder=""
  fi

  print -r -- "ready=$ready"
  print -r -- "source=$chosen"
  print -r -- "data=$data"
  print -r -- "data_lang_pak=$data_lang"
  print -r -- "in_use_path=$in_use_path"
  print -r -- "in_use_label=$in_use_label"
  print -r -- "openq4_commit=${OPENQ4_COMMIT[1,8]}"
  print -r -- "bundle_source_dir=$bundle_src_dir"
  print -r -- "depot=$DEPOT_IS"
  print -r -- "depot_dir=$DEPOT_DIR"
  print -r -- "depot_core_paks=$DEPOT_CORE_VALID"
  print -r -- "depot_lang_pak=$DEPOT_LANG_OK"
  print -r -- "depot_copied=$(q4m_has_data "$Q4M_DEPOT_COPY" && print 1 || print 0)"
  print -r -- "depot_message=$(q4m_conf_get depot_error)"
  print -r -- "steam=$STEAM_IS"
  print -r -- "steam_dir=$STEAM_FOUND_DIR"
  print -r -- "bottle_source=$bottle_src"
  print -r -- "steam_copied=$(q4m_has_data "$Q4M_STEAM_COPY" && print 1 || print 0)"
  print -r -- "steam_message=$(q4m_conf_get steam_error)"
  print -r -- "steam_app=$(q4m_steam_app_state)"
  print -r -- "folder=$folder"
  print -r -- "folder_state=$folder_state"
  print -r -- "folder_message=$folder_message"
  print -r -- "folder_lang_pak=$folder_lang"
  print -r -- "imported_from=$(q4m_has_data "$Q4M_IMPORTED" && print -r -- "$folder" || true)"
  print -r -- "import_bytes=$([[ -n "$copying" ]] && q4m_tree_bytes "$copying" || print 0)"
  print -r -- "import_total=$([[ -n "$copying" ]] && q4m_conf_get import_total || print 0)"
  print -r -- "home_config_present=$home_cfg_present"
  print -r -- "home_config_dir=$Q4M_HOME/baseoq4"
  print -r -- "detected_config_dir=$DETECTED_CONFIG_DIR"
  print -r -- "detected_config_label=$DETECTED_CONFIG_LABEL"
  print -r -- "detected_config_count=$DETECTED_CONFIG_COUNT"
  print -r -- "imported_config_from=$(q4m_kv_get "$Q4M_CONFIG_CONF" config_source)"
  print -r -- "starter_config_applied=$starter_applied"
  print -r -- "map_pack_installed=$(q4m_map_pack_count)"
  print -r -- "map_pack_total=$#Q4M_MAP_PACK"
  print -r -- "pref_metal_hud=$(q4m_pref_get metal_hud)"
  print -r -- "pref_fps=$(q4m_pref_get fps)"
  print -r -- "pref_skip_launcher=$(q4m_pref_get skip_launcher)"
  print -r -- "pref_debug_logging=$(q4m_pref_get debug_logging)"
  print -r -- "busy=$busy"
}

cmd_check() {
  local kind=${1:-} target=${2:-}
  [[ "$kind" == folder && -n "$target" ]] || die "usage: q4-metal.zsh check folder <dir>"
  local resolved="${target:A}"
  local PROBE_IS PROBE_CORE_FOUND PROBE_CORE_VALID PROBE_CORE_BYTES PROBE_LANG_OK PROBE_LANG_NAME PROBE_HAS_TEMP PROBE_MTIME PROBE_ORIGIN
  q4m_probe_retail_dir "$resolved"
  local state=missing msg=""
  local copy
  for copy in "$Q4M_IMPORTED" "$Q4M_STEAM_COPY" "$Q4M_DEPOT_COPY"; do
    if [[ "$resolved" == "${copy:A}" || "$resolved" == "${copy:A}/q4base" ]]; then
      print -r -- "folder=$resolved"
      print -r -- "folder_state=missing"
      print -r -- "folder_message=That folder is the copy already made."
      print -r -- "folder_lang_pak=0"
      return 0
    fi
  done
  if (( PROBE_HAS_TEMP )); then
    msg="Download still in progress (temporary files found)."
  elif (( PROBE_CORE_VALID == 22 )); then
    state=ok
    if (( PROBE_LANG_OK )); then
      msg="22 core paks and $PROBE_LANG_NAME found."
    else
      msg="22 core paks found (no base language archive zpak_<lang>.pk4)."
    fi
  elif (( PROBE_CORE_FOUND > 0 )); then
    msg="Incomplete q4base ($PROBE_CORE_VALID of 22 valid pak001-pak022.pk4 files)."
  else
    msg="No retail q4base pak001-pak022.pk4 found in that folder."
  fi
  print -r -- "folder=$resolved"
  print -r -- "folder_state=$state"
  print -r -- "folder_message=$msg"
  print -r -- "folder_lang_pak=$PROBE_LANG_OK"
}

q4m_copy_retail() {
  local chosen="${1:A}" to="$2" key="$3" skip_lang="${4:-0}"
  q4m_conf_set "$key" ""
  local PROBE_IS PROBE_CORE_FOUND PROBE_CORE_VALID PROBE_CORE_BYTES PROBE_LANG_OK PROBE_LANG_NAME PROBE_HAS_TEMP PROBE_MTIME PROBE_ORIGIN
  q4m_probe_retail_dir "$chosen"
  if (( PROBE_HAS_TEMP )); then
    q4m_conf_set "$key" "Download still in progress."
    say "$chosen: temporary files present" >&2; return 1
  fi
  if (( PROBE_CORE_VALID != 22 )); then
    q4m_conf_set "$key" "Incomplete q4base ($PROBE_CORE_VALID of 22 valid core paks)."
    say "$chosen: expected 22 valid core pak001-pak022.pk4 files, found $PROBE_CORE_VALID" >&2; return 1
  fi
  if (( ! skip_lang && ! PROBE_LANG_OK )); then
    q4m_conf_set "$key" "Missing base language archive (such as zpak_english.pk4)."
    say "$chosen: missing unsuffixed language archive zpak_<lang>.pk4 (pass --no-lang to import anyway)" >&2; return 1
  fi
  COPIED_ORIGIN="${PROBE_ORIGIN:-$chosen}"

  local -a Q4M_SEARCH_DIRS=()
  local Q4M_SEARCH_ORIGIN=""
  q4m_retail_search_dirs "$chosen"

  local -A chosen_paks=()
  local d f low
  local -i total_bytes=0 sz=0
  for d in "${Q4M_SEARCH_DIRS[@]}"; do
    for f in "$d"/*.(#i)pk4(N.); do
      low="${(L)f:t}"
      case "$low" in
        pak[0-9].pk4|zpak_english_awakening.pk4) continue ;;
      esac
      if [[ -z "${chosen_paks[$low]:-}" ]]; then
        chosen_paks[$low]="$f"
        sz="$(q4m_file_size "$f")"
        total_bytes=$(( total_bytes + sz ))
      fi
    done
  done

  local -A chosen_mod_paks=()
  local mod_name mod_root mod_dir mod_pak mod_low mod_key
  for mod_name in q4mp q4max; do
    for d in "${Q4M_SEARCH_DIRS[@]}"; do
      mod_root="$d"
      [[ "${(L)d:t}" == "q4base" ]] && mod_root="${d:h}"
      for mod_dir in "$mod_root"/(#i)${mod_name}(N/); do
        for mod_pak in "$mod_dir"/*.(#i)pk4(N.); do
          [[ -r "$mod_pak" ]] || continue
          mod_low="${(L)mod_pak:t}"
          mod_key="$mod_name/$mod_low"
          if [[ -z "${chosen_mod_paks[$mod_key]:-}" ]]; then
            chosen_mod_paks[$mod_key]="$mod_pak"
            sz="$(q4m_file_size "$mod_pak")"
            total_bytes=$(( total_bytes + sz ))
          fi
        done
      done
    done
  done

  (( ${#chosen_paks} >= 22 )) || { q4m_conf_set "$key" "No retail .pk4 files found."; return 1; }
  q4m_conf_set import_total "$total_bytes"
  mkdir -p "$Q4M_STORE"
  rm -rf "$to.new"
  mkdir -p "$to.new/q4base"
  local src_file
  for low in ${(ok)chosen_paks}; do
    src_file="${chosen_paks[$low]}"
    if ! q4m_copy_in "$src_file" "$to.new/q4base/$low"; then
      rm -rf "$to.new"
      q4m_conf_set "$key" "$low could not be copied."
      say "$src_file does not copy" >&2; return 1
    fi
  done
  local -i mod_count=0
  for mod_key in ${(ok)chosen_mod_paks}; do
    mod_name="${mod_key%%/*}"
    mod_low="${mod_key#*/}"
    mod_pak="${chosen_mod_paks[$mod_key]}"
    mkdir -p "$to.new/$mod_name"
    if ! q4m_copy_in "$mod_pak" "$to.new/$mod_name/$mod_low"; then
      rm -rf "$to.new"
      q4m_conf_set "$key" "$mod_name/$mod_low could not be copied."
      say "$mod_pak does not copy" >&2; return 1
    fi
    (( mod_count += 1 ))
  done
  if [[ ! -d "$to.new/q4max" && -d "$to/q4max" ]]; then
    local -a keep_q4max=( "$to/q4max"/*.(#i)pk4(N.) )
    if (( ${#keep_q4max} > 0 )); then
      mkdir -p "$to.new/q4max"
      for mod_pak in "${keep_q4max[@]}"; do
        cp -p "$mod_pak" "$to.new/q4max/${mod_pak:t}" || {
          rm -rf "$to.new"
          q4m_conf_set "$key" "q4max/${mod_pak:t} could not be preserved."
          say "$mod_pak does not preserve" >&2; return 1
        }
      done
    fi
  fi
  rm -rf "$to"
  mv "$to.new" "$to"
  if ! q4m_has_data "$to"; then
    q4m_conf_set "$key" "The copy did not finish."
    return 1
  fi
  if (( mod_count > 0 )); then
    say "imported ${#chosen_paks} q4base and $mod_count mod .pk4 file(s) into $to"
  else
    say "imported ${#chosen_paks} .pk4 file(s) into $to/q4base"
  fi
}

cmd_use() {
  local what=${1:-} busy="$(q4m_busy_now)" step="" skip_lang=0 dir="" arg
  local origin_path="" origin_label=""
  COPIED_ORIGIN=""
  [[ -z "$busy" ]] || die "$busy is still running: wait for it, then try again"
  shift 2>/dev/null || true
  case "$what" in
    depot)
      for arg in "$@"; do
        case "$arg" in
          --no-lang) skip_lang=1 ;;
          *) die "usage: q4-metal.zsh use depot [--no-lang] | use steam | use folder <dir> [--no-lang] | use none" ;;
        esac
      done
      q4m_depot_state
      if [[ "$DEPOT_IS" == found ]] || (( skip_lang && DEPOT_CORE_VALID == 22 && ! DEPOT_HAS_TEMP )); then
        if ! { q4m_has_data "$Q4M_DEPOT_COPY" && q4m_client_running; }; then step=use-depot; fi
      elif q4m_has_data "$Q4M_DEPOT_COPY"; then
        step=""
      elif (( DEPOT_CORE_VALID == 22 && ! DEPOT_LANG_OK )); then
        die "Steam depot in $DEPOT_DIR has 22 core paks but no base language archive (run download_depot 2210 2213, or pass --no-lang)"
      else
        die "Steam depot for app 2210 is not ready (depot=$DEPOT_IS in $DEPOT_DIR): run download_depot 2210 2211 and download_depot 2210 2213"
      fi ;;
    steam)
      (( $# == 0 )) || die "usage: q4-metal.zsh use steam"
      q4m_steam_state
      [[ "$STEAM_IS" == found ]] || die "no Quake 4 bottle found (steam=$STEAM_IS): use depot or use folder <dir>"
      if (( STEAM_IN_BOTTLE )) && ! { q4m_has_data "$Q4M_STEAM_COPY" && q4m_client_running; }; then step=use-steam; fi ;;
    folder)
      dir=${1:-}
      [[ -n "$dir" ]] || die "usage: q4-metal.zsh use folder <dir> [--no-lang]"
      shift
      for arg in "$@"; do
        case "$arg" in
          --no-lang) skip_lang=1 ;;
          *) die "usage: q4-metal.zsh use folder <dir> [--no-lang]" ;;
        esac
      done
      [[ "$(q4m_conf_get source)" != folder ]] || ! q4m_client_running || die "Quake 4 runs on the copy that would be replaced: stop it first"
      step=use-folder ;;
    none)
      q4m_conf_set source ""
      q4m_conf_set source_path ""
      q4m_conf_set source_label ""
      q4m_conf_set folder_error ""
      q4m_conf_set folder_tried ""
      q4m_conf_set depot_error ""
      rm -f "$Q4M_CURRENT"
      say "no source is chosen (copied data stays on disk)"
      return 0 ;;
    *)
      die "usage: q4-metal.zsh use depot [--no-lang] | use steam | use folder <dir> [--no-lang] | use none" ;;
  esac

  mkdir -p "$Q4M_STORE"
  if [[ -n "$step" ]]; then
    print -r -- "$step $$" >"$Q4M_BUSY"
    case "$what" in
      depot)  q4m_copy_retail "$DEPOT_DIR" "$Q4M_DEPOT_COPY" depot_error "$skip_lang" ;;
      steam)  q4m_copy_retail "$STEAM_FOUND_DIR" "$Q4M_STEAM_COPY" steam_error 1 ;;
      folder)
        q4m_conf_set folder_tried "${dir:A}"
        q4m_copy_retail "$dir" "$Q4M_IMPORTED" folder_error "$skip_lang" && {
          q4m_conf_set folder "${dir:A}"
          q4m_conf_set folder_tried ""
        } ;;
    esac || { rm -f "$Q4M_BUSY"; return 1; }
    rm -f "$Q4M_BUSY"
  fi

  case "$what" in
    depot)
      if [[ -n "$step" ]]; then
        origin_path="${DEPOT_DIR:A}"
        q4m_conf_set depot_source_path "$origin_path"
      else
        origin_path="$(q4m_conf_get depot_source_path)"
        [[ -n "$origin_path" ]] || origin_path="${DEPOT_DIR:+${DEPOT_DIR:A}}"
        [[ -n "$origin_path" ]] || origin_path="$Q4M_DEPOT_COPY"
      fi
      origin_label="Steam (macOS)" ;;
    steam)
      if (( STEAM_IN_BOTTLE )); then
        origin_path="${STEAM_FOUND_DIR:A}"
        origin_label="$(q4m_bottle_source_label "$origin_path")"
        q4m_conf_set steam_source_path "$origin_path"
        q4m_conf_set steam_source_label "$origin_label"
      else
        origin_path="$(q4m_conf_get steam_source_path)"
        origin_label="$(q4m_conf_get steam_source_label)"
        [[ -n "$origin_path" ]] || origin_path="$Q4M_STEAM_COPY"
        [[ -n "$origin_label" ]] || origin_label="Existing Quake 4 bottle"
      fi ;;
    folder)
      origin_path="${COPIED_ORIGIN:-${dir:A}}"
      origin_label="$(q4m_bottle_source_label "$origin_path" "Existing Quake 4 folder")" ;;
  esac
  [[ "$what" == folder ]] || { q4m_conf_set folder_error ""; q4m_conf_set folder_tried ""; }
  q4m_conf_set source "$what"
  q4m_conf_set source_path "$origin_path"
  q4m_conf_set source_label "$origin_label"
  q4m_point_current "$(q4m_source_dir "$what")"
  if [[ "${Q4M_IMPORT_CONFIG:-0}" == 1 && ! -f "$Q4M_HOME/q4base/Quake4Config.cfg" ]]; then
    q4m_discover_config
    [[ -z "$DETECTED_CONFIG_DIR" ]] || cmd_import_config "$DETECTED_CONFIG_DIR"
  fi
  say "Quake 4 Native plays with $what ($(q4m_source_dir "$what")/q4base)"
}

q4m_bundle_defaults() {
  case "${Q4M_BUNDLE:-checkout}" in
    checkout)
      BUNDLE_LOGS="$Q4M_LOGS"
      BUNDLE_UPDATES="$WORK/updates"
      BUNDLE_WORK="$Q4M_WORK"
      BUNDLE_STORE="$Q4M_STORE"
      BUNDLE_HOME="$Q4M_HOME"
      BUNDLE_DATA=(
        "$Q4M_DEPOT_COPY"
        "$Q4M_STEAM_COPY"
        "$Q4M_IMPORTED"
        '${HOME}/Library/Application Support/Steam/steamapps/common/Quake 4'
      ) ;;
    shared)
      BUNDLE_LOGS='${HOME}/Library/Logs/Quakes on Mac'
      BUNDLE_UPDATES='${HOME}/Library/Caches/Quakes on Mac/updates'
      BUNDLE_WORK='${HOME}/Library/Application Support/Quakes on Mac/games/quake4'
      BUNDLE_STORE='${Q4M_WORK}/data'
      BUNDLE_HOME='${Q4M_WORK}/home'
      BUNDLE_DATA=() ;;
    *)
      die "Q4M_BUNDLE must be checkout, shared, or app (got '${Q4M_BUNDLE:-}')" ;;
  esac
}

q4m_put_licenses() {
  local app="$1"
  local to="$app/Contents/Resources/Licenses"
  local oal_to="$to/openal-soft"
  rm -rf "$to"
  mkdir -p "$to" "$oal_to"

  [[ -d "$Q4M_SRC/LICENSES" ]] || die "missing $Q4M_SRC/LICENSES: run scripts/q4-metal.zsh fetch first"
  cp -f "$Q4M_SRC/LICENSE" "$to/LICENSE" || die "missing openQ4 LICENSE"
  cp -f "$Q4M_SRC/LICENSING.md" "$to/LICENSING.md" || die "missing openQ4 LICENSING.md"
  local f
  for f in DOOM-3-ADDITIONAL-TERMS.txt DOOM-3-BFG-ADDITIONAL-TERMS.txt QUAKE-4-SDK-EULA.rtf \
           RmlUi.txt JsonCpp.txt libtess2.txt zlib-ng.txt MD4.txt KHRONOS-GLES-MIT.txt; do
    cp -f "$Q4M_SRC/LICENSES/$f" "$to/$f" || die "missing openQ4 LICENSES/$f"
  done

  python3 - "$Q4M_SRC/subprojects/stb_vorbis/stb_vorbis.c" "$to/stb_vorbis.txt" <<'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
marker = "This software is available under 2 licenses"
idx = src.rfind(marker)
if idx < 0:
    sys.exit("stb_vorbis license block not found")
tail = src[idx:].strip()
tail = tail.rstrip("*/").strip()
out = "stb_vorbis (Ogg Vorbis audio decoder by Sean Barrett)\n\n" + tail + "\n"
pathlib.Path(sys.argv[2]).write_text(out, encoding="utf-8")
PY

  if [[ -s "$Q4M_DEPS/share/licenses/SDL3/LICENSE.txt" ]]; then
    cp -f "$Q4M_DEPS/share/licenses/SDL3/LICENSE.txt" "$to/SDL3-zlib.txt"
  elif [[ -s "$Q4M_DEPS_BUILD/SDL3-${SDL3_VER}/LICENSE.txt" ]]; then
    cp -f "$Q4M_DEPS_BUILD/SDL3-${SDL3_VER}/LICENSE.txt" "$to/SDL3-zlib.txt"
  elif [[ -s "$Q4M_DEPS_TARBALLS/SDL3-${SDL3_VER}.tar.gz" ]]; then
    tar -xOzf "$Q4M_DEPS_TARBALLS/SDL3-${SDL3_VER}.tar.gz" "SDL3-${SDL3_VER}/LICENSE.txt" >"$to/SDL3-zlib.txt"
  else
    die "missing SDL3 LICENSE.txt (run scripts/q4-metal.zsh deps first)"
  fi

  local oal_src_lic="$Q4M_DEPS/openal-soft/share/licenses/openal-soft"
  if [[ -d "$oal_src_lic" ]]; then
    for f in COPYING LICENSE-pffft LICENSE-fmt LICENSE-gsl SOURCE.md "openal-soft-${OPENAL_VER}.tar.gz"; do
      cp -f "$oal_src_lic/$f" "$oal_to/$f" || die "missing OpenAL Soft collateral $oal_src_lic/$f"
    done
  else
    local oal_tgz="$Q4M_DEPS_TARBALLS/openal-soft-${OPENAL_VER}.tar.gz"
    [[ -s "$oal_tgz" ]] || die "missing OpenAL Soft tarball $oal_tgz (run scripts/q4-metal.zsh deps first)"
    cp -f "$Q4M_SRC/src/external/openal-soft/COPYING" "$oal_to/COPYING"
    cp -f "$Q4M_SRC/src/external/openal-soft/SOURCE.md" "$oal_to/SOURCE.md"
    cp -f "$oal_tgz" "$oal_to/openal-soft-${OPENAL_VER}.tar.gz"
    tar -xOzf "$oal_tgz" "openal-soft-${OPENAL_VER}/LICENSE-pffft" >"$oal_to/LICENSE-pffft"
    tar -xOzf "$oal_tgz" "openal-soft-${OPENAL_VER}/fmt-11.2.0/LICENSE" >"$oal_to/LICENSE-fmt"
    tar -xOzf "$oal_tgz" "openal-soft-${OPENAL_VER}/gsl/LICENSE" >"$oal_to/LICENSE-gsl"
  fi

  cp -f "$SHARED/kit/Resources/Fonts/BarlowCondensed-OFL.txt" "$to/BarlowCondensed-OFL.txt"
  cp -f "$SHARED/applauncher/LICENSE" "$to/applauncher-LGPL-2.1.txt"
  cp -f "$SHARED/kit/LICENSE" "$to/launcher-kit-MIT.txt"
  if [[ -d "$app/Contents/Frameworks/Sparkle.framework" ]]; then
    if [[ -n "${Q4M_SPARKLE_LICENSE:-}" && -f "$Q4M_SPARKLE_LICENSE" ]]; then
      cp -f "$Q4M_SPARKLE_LICENSE" "$to/Sparkle-LICENSE.txt"
    else
      local -a spk_lics=("$SHARED"/.cache/sparkle-*/LICENSE(N.))
      (( $#spk_lics > 0 )) && cp -f "$spk_lics[1]" "$to/Sparkle-LICENSE.txt"
    fi
  fi

  cat >"$to/README.txt" <<TXT
Quake 4 Native: components, licenses, and corresponding source

1. Engine and native Metal 3 renderer
   Contents/MacOS/openQ4-client_arm64
   Contents/Frameworks/renderer-mtl_arm64.dylib
   Contents/Resources/q4mtl.metallib
   Built from openQ4 ($OPENQ4_URL) at commit $OPENQ4_COMMIT with patches/openq4/ and q4mtl/.
   License: GNU General Public License v3.0 with DOOM 3 / DOOM 3 BFG Additional Terms
   (LICENSE, LICENSING.md, DOOM-3-ADDITIONAL-TERMS.txt, DOOM-3-BFG-ADDITIONAL-TERMS.txt).
   Corresponding source: Contents/Resources/source/.

2. Game module
   Contents/Frameworks/game_arm64.dylib
   License: Quake 4 SDK End User License Agreement (QUAKE-4-SDK-EULA.rtf).
   Free, non-commercial distribution only, for use with a licensed retail copy of Quake 4.

3. OpenAL Soft $OPENAL_VER (dynamically linked)
   Contents/Frameworks/libopenal.1.dylib
   License: GNU Library General Public License v2.0 or later.
   Notices and corresponding source archive: Licenses/openal-soft/
   (COPYING, LICENSE-pffft, LICENSE-fmt, LICENSE-gsl, SOURCE.md, openal-soft-${OPENAL_VER}.tar.gz).

4. SDL3 $SDL3_VER (dynamically linked, Metal-only: SDL_OPENGL=OFF, SDL_VULKAN=OFF)
   Contents/Frameworks/libSDL3.0.dylib
   License: zlib License (SDL3-zlib.txt).

5. Bundled libraries and assets
   RmlUi (RmlUi.txt), JsonCpp (JsonCpp.txt), libtess2 (libtess2.txt),
   zlib-ng (zlib-ng.txt), stb_vorbis (stb_vorbis.txt), MD4 (MD4.txt),
   Khronos enum definitions (KHRONOS-GLES-MIT.txt),
   Barlow Condensed font (BarlowCondensed-OFL.txt).

6. Native bundle launcher
   Contents/MacOS/launch (compiled from shared/applauncher/applauncher.c)
   License: GNU Lesser General Public License v2.1 or later (applauncher-LGPL-2.1.txt).

Retail Quake 4 game assets (q4base) are never bundled.
TXT
}

q4m_put_source() {
  local app="$1"
  local src_out="$app/Contents/Resources/source"
  rm -rf "$src_out"
  mkdir -p "$src_out/patches/openq4" "$src_out/q4mtl" "$src_out/applauncher" "$src_out/scripts/release"

  {
    print -r -- "url=$OPENQ4_URL"
    print -r -- "commit=$OPENQ4_COMMIT"
  } >"$src_out/OPENQ4_COMMIT"

  cp -f "$Q4M_PATCH_DIR"/*.patch "$src_out/patches/openq4/"
  rsync -rc --exclude '.q4m-overlay-stamp' --exclude '*.o' --exclude '*.air' --exclude '*.metallib' \
    "$Q4M_OVERLAY_DIR/" "$src_out/q4mtl/"
  cp -f "$SHARED/applauncher/applauncher.c" "$src_out/applauncher/applauncher.c"
  cp -f "$SHARED/applauncher/applauncher_handover.h" "$src_out/applauncher/applauncher_handover.h"

  local f
  for f in q4-metal.zsh check-q4m-patches.zsh check-q4m-shaders.zsh; do
    [[ -f "$ROOT/scripts/$f" ]] && cp -f "$ROOT/scripts/$f" "$src_out/scripts/$f"
  done
  for f in common.zsh release-native.zsh; do
    [[ -f "$SHARED/scripts/$f" ]] && cp -f "$SHARED/scripts/$f" "$src_out/scripts/$f"
  done
  for f in quake4-native.zsh quake4-native.entitlements.plist; do
    [[ -f "$ROOT/scripts/release/$f" ]] && cp -f "$ROOT/scripts/release/$f" "$src_out/scripts/release/$f"
  done

  cat >"$src_out/README.txt" <<TXT
Corresponding Source for Quake 4 Native (GPLv3 section 6 and LGPL 2.1)

Upstream openQ4 repository: $OPENQ4_URL
Pinned upstream commit:     $OPENQ4_COMMIT

This directory carries the complete modification set applied on top of pinned openQ4:
  - OPENQ4_COMMIT        exact upstream URL and commit SHA
  - patches/openq4/      ordered patch series applied cleanly to $OPENQ4_COMMIT
  - q4mtl/               native Metal 3 renderer module and MSL shaders (GPL-3.0-or-later)
  - applauncher/         applauncher.c and applauncher_handover.h (LGPL-2.1-or-later)
  - scripts/             build, audit, shader verification, and packaging scripts

OpenAL Soft $OPENAL_VER corresponding source archive is in:
  Contents/Resources/Licenses/openal-soft/openal-soft-${OPENAL_VER}.tar.gz

To reproduce the build on Apple Silicon macOS:
  scripts/q4-metal.zsh fetch
  scripts/q4-metal.zsh deps
  scripts/q4-metal.zsh build
  scripts/q4-metal.zsh bundle
TXT
}

q4m_write_info_plist() {
  local app="$1" window="${2:-1}"
  local short="${Q4M_APP_VERSION}-dev" number="${OPENQ4_COMMIT[1,8]}" more=""
  if (( Q4M_RELEASE )); then
    short="$Q4M_APP_VERSION"
    number="$Q4M_APP_VERSION"
    more+="  <key>CFBundleDevelopmentRegion</key><string>en</string>"$'\n'
    more+="  <key>LSArchitecturePriority</key><array><string>arm64</string></array>"$'\n'
    more+="  <key>NSHumanReadableCopyright</key><string>Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake 4 is a trademark of id Software LLC. Built from openQ4 (GPLv3) and q4mtl.</string>"$'\n'
  fi
  if [[ -f "$ROOT/release/AppIcon.icon/icon.json" ]]; then
    more+="  <key>CFBundleIconFile</key><string>AppIcon</string>"$'\n'
    more+="  <key>CFBundleIconName</key><string>AppIcon</string>"$'\n'
  fi
  if [[ -n "${Q4M_FEED_URL:-}" ]]; then
    (( window )) || die "Q4M_FEED_URL requires FirstStart window"
    [[ "${Q4M_ED_PUBLIC_KEY:-}" == [A-Za-z0-9+/=]## ]] || die "Q4M_FEED_URL requires Q4M_ED_PUBLIC_KEY"
    [[ "$Q4M_FEED_URL" == https://[A-Za-z0-9._~/-]## ]] || die "Q4M_FEED_URL is not https: $Q4M_FEED_URL"
    more+="  <key>SUFeedURL</key><string>$Q4M_FEED_URL</string>"$'\n'
    more+="  <key>SUPublicEDKey</key><string>$Q4M_ED_PUBLIC_KEY</string>"$'\n'
    more+="  <key>SUEnableAutomaticChecks</key><false/>"$'\n'
    more+="  <key>SUVerifyUpdateBeforeExtraction</key><true/>"$'\n'
    more+="  <key>SUAllowsAutomaticUpdates</key><false/>"$'\n'
    more+="  <key>SUAutomaticallyUpdate</key><false/>"$'\n'
  fi
  cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$Q4M_BUNDLE_NAME</string>
  <key>CFBundleDisplayName</key><string>$Q4M_BUNDLE_NAME</string>
  <key>CFBundleIdentifier</key><string>$Q4M_BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>launch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$short</string>
  <key>CFBundleVersion</key><string>$number</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.action-games</string>
  <key>LSSupportsGameMode</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDesktopFolderUsageDescription</key><string>Collect Logs saves its zip file to your Desktop.</string>
  <key>OpenQ4RuntimeLayout</key><string>self-contained-v1</string>
$more</dict>
</plist>
PLIST
  if [[ "$UNAME_S" == Darwin ]]; then
    plutil -lint -s "$app/Contents/Info.plist" || die "$app/Contents/Info.plist is not a valid plist"
  fi
  printf 'APPL????' >"$app/Contents/PkgInfo"
}

q4m_compile_applauncher() {
  local app="$1"
  mkdir -p "$app/Contents/MacOS"
  run_throttled cc -O2 ${=Q4M_LAUNCHER_ARCH} -Wall -Wextra \
    -ffile-prefix-map="$ROOT/"= -ffile-prefix-map="$SHARED/"= \
    -o "$app/Contents/MacOS/launch" "$SHARED/applauncher/applauncher.c" \
    || die "applauncher.c failed to compile"
  if [[ "$UNAME_S" == Darwin ]]; then
    strip -x "$app/Contents/MacOS/launch" 2>/dev/null || true
  fi
}

q4m_write_launcher_conf() {
  mkdir -p "$1/Contents/Resources"
  q4m_launcher_conf "${2:-1}" >"$1/Contents/Resources/launcher.conf"
}

q4m_launcher_conf() {
  local window="$1"
  q4m_bundle_defaults
  local exe_arch="arm64"
  if (( ! Q4M_RELEASE )) && [[ "$UNAME_S" != Darwin ]]; then
    exe_arch="$Q4M_ARCH_TAG"
  fi
  local data_tail=""
  (( $#BUNDLE_DATA > 0 )) && data_tail="|${(j:|:)BUNDLE_DATA}"

  {
    print -r -- "# written by scripts/q4-metal.zsh bundle"
    print -r -- "run openQ4-client_${exe_arch}"
    print -r -- "env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
    print -r -- "env QOM_LOGS=$BUNDLE_LOGS"
    print -r -- "env Q4M_WORK=$BUNDLE_WORK"
    print -r -- "env Q4M_STORE=$BUNDLE_STORE"
    print -r -- "env Q4M_HOME=$BUNDLE_HOME"
    print -r -- 'env Q4M_APP=${APPLAUNCHER_FOLDER}/../..'
    print -r -- 'log ${QOM_LOGS}/q4-metal.log'
    if (( window )); then
      print -r -- "window FirstStart"
      print -r -- "env APPLAUNCHER_WINDOW=1"
    fi
    if (( window )) && [[ -n "${Q4M_FEED_URL:-}" ]]; then
      print -r -- "env QOM_UPDATE_AVAILABLE=$BUNDLE_UPDATES/quake4-native.available"
      print -r -- 'window-if ${QOM_UPDATE_AVAILABLE}'
      print -r -- "daily $BUNDLE_UPDATES/quake4-native.checked|FirstStart --check-updates"
    fi
    print -rl -- "arg +set" "arg fs_basepath" "arg-folder-with q4base/pak001.pk4|\${Q4M_DATA:-}|\${Q4M_STORE}/current${data_tail}"
    print -rl -- "arg +set" "arg fs_homepath" 'arg ${Q4M_HOME}'
    print -rl -- "arg +set" "arg fs_savepath" 'arg ${Q4M_HOME}'
    print -rl -- "arg +set" "arg r_renderApi" "arg metal"
    print -r -- "args-env Q4M_LAUNCH_ARGS"
    print -rl -- "arg +set" "arg r_swapInterval" "arg 0"
    print -rl -- "arg +set" "arg r_fullscreen" "arg 1"
    print -rl -- "arg +set" "arg r_mode" "arg -2"
  }
}

q4m_write_version_file() {
  local app="$1"
  local commit="unknown" dirty=""
  if git -C "$ROOT" rev-parse HEAD >/dev/null 2>&1; then
    commit="$(git -C "$ROOT" rev-parse HEAD)"
    [[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ]] || dirty=" with changes"
  fi
  local version
  version="$(
    print -r -- "version $Q4M_APP_VERSION"
    print -r -- "commit ${commit}${dirty}"
    print -r -- "openq4 $OPENQ4_COMMIT"
    print -r -- "sdl3 $SDL3_VER"
    print -r -- "openal-soft $OPENAL_VER"
  )"
  local file="$app/Contents/Resources/VERSION"
  [[ -f "$file" && "$(<"$file")" == "$version" ]] || print -r -- "$version" > "$file"
}

q4m_stage_firststart_resources() {
  local app="$1"
  local res="$app/Contents/Resources"
  mkdir -p "$res/Fonts" "$res/Art" "$res/scripts"
  cp -f "$SHARED/kit/Resources/Fonts/BarlowCondensed-Bold.ttf" "$res/Fonts/"
  cp -f "$ROOT/docs/design-assets/q4-background.jpg" "$res/Art/"
  cp -f "$ROOT/docs/design-assets/q4-logo.png" "$res/Art/"
  cp -p "$ROOT/scripts/q4-metal.zsh" "$res/scripts/q4-metal.zsh"
  if [[ -f "$SHARED/scripts/common.zsh" ]]; then
    cp -p "$SHARED/scripts/common.zsh" "$res/scripts/common.zsh"
  else
    cp -p "$ROOT/scripts/common.zsh" "$res/scripts/common.zsh"
  fi
  print -rl -- "game=quake4" "script=scripts/q4-metal.zsh" >"$res/first-start.conf"
}

q4m_put_icon() {
  local app="$1"
  [[ "$UNAME_S" == Darwin ]] || return 0
  local doc="$ROOT/release/AppIcon.icon"
  local out="$Q4M_BUILD/icon"
  [[ -f "$doc/icon.json" ]] || die "missing Liquid Glass icon document $doc/icon.json"
  xcrun -f actool >/dev/null 2>&1 || die "xcrun actool not found"
  mkdir -p "$Q4M_LOGS"
  rm -rf "$out"
  mkdir -p "$out"
  xcrun actool "$doc" --compile "$out" --platform macosx --minimum-deployment-target 15.0 \
    --app-icon AppIcon --output-partial-info-plist "$out/partial.plist" \
    >"$Q4M_LOGS/q4m-build-icon.log" 2>&1 || {
      cat "$Q4M_LOGS/q4m-build-icon.log" >&2
      die "xcrun actool failed to compile $doc"
    }
  [[ -s "$out/Assets.car" && -s "$out/AppIcon.icns" ]] || die "actool did not produce Assets.car and AppIcon.icns"
  cp -f "$out/Assets.car" "$out/AppIcon.icns" "$app/Contents/Resources/"
}

Q4M_SPARKLE_LICENSE=""
q4m_put_firststart_darwin() {
  local app="$1"
  local b="$ROOT/app/build.zsh"
  local from="${Q4M_FIRSTSTART:-}"
  if [[ "$from" == 0 ]]; then
    return 1
  fi
  if [[ -z "$from" ]]; then
    mkdir -p "$Q4M_LOGS"
    say "building FirstStart (app)"
    zsh "$b" >"$Q4M_LOGS/q4m-build-firststart.log" 2>&1 || {
      tail -30 "$Q4M_LOGS/q4m-build-firststart.log" >&2
      die "FirstStart build failed: $Q4M_LOGS/q4m-build-firststart.log"
    }
    from="$ROOT/app/.build"
  fi
  [[ -x "$from/FirstStart" ]] || die "missing FirstStart executable at $from/FirstStart"
  cp -f "$from/FirstStart" "$app/Contents/MacOS/FirstStart"
  q4m_stage_firststart_resources "$app"

  if [[ -n "$(otool -L "$app/Contents/MacOS/FirstStart" 2>/dev/null | grep 'Sparkle.framework' || true)" || -n "${Q4M_FEED_URL:-}" ]]; then
    local spk_src=""
    if [[ -n "${Q4M_SPARKLE:-}" && -d "$Q4M_SPARKLE/Sparkle.framework" ]]; then
      spk_src="$Q4M_SPARKLE/Sparkle.framework"
      Q4M_SPARKLE_LICENSE="$Q4M_SPARKLE/LICENSE"
    elif [[ -d "$from/Frameworks/Sparkle.framework" ]]; then
      spk_src="$from/Frameworks/Sparkle.framework"
      local -a spk_lics=("$SHARED"/.cache/sparkle-*/LICENSE(N.))
      (( $#spk_lics > 0 )) && Q4M_SPARKLE_LICENSE="$spk_lics[1]"
    fi
    [[ -d "$spk_src" ]] || die "Sparkle.framework required by FirstStart not found"
    mkdir -p "$app/Contents/Frameworks"
    rm -rf "$app/Contents/Frameworks/Sparkle.framework"
    ditto "$spk_src" "$app/Contents/Frameworks/Sparkle.framework"
    rm -rf "$app/Contents/Frameworks/Sparkle.framework/XPCServices" \
           "$app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
  fi
  return 0
}

q4m_sign_item() {
  local target="$1"
  local -a args=(--force --sign "$Q4M_SIGN_IDENTITY")
  if [[ "$Q4M_SIGN_IDENTITY" != "-" ]]; then
    [[ -f "$Q4M_ENTITLEMENTS" ]] || die "missing entitlements file: $Q4M_ENTITLEMENTS"
    args+=(--options runtime --timestamp --entitlements "$Q4M_ENTITLEMENTS")
  fi
  codesign "${args[@]}" "$target"
}

cmd_bundle_dry() {
  local target_app="${1:-$Q4M_APP}"
  local window=1
  [[ "${Q4M_FIRSTSTART:-}" == 0 ]] && window=0
  rm -rf "$target_app"
  mkdir -p "$target_app/Contents/MacOS" "$target_app/Contents/Frameworks" "$target_app/Contents/Resources"
  q4m_write_info_plist "$target_app" "$window"
  q4m_compile_applauncher "$target_app"
  q4m_write_launcher_conf "$target_app" "$window"
  if (( window )); then
    q4m_stage_firststart_resources "$target_app"
  fi
  q4m_write_version_file "$target_app"
  q4m_put_licenses "$target_app"
  q4m_put_source "$target_app"
  say "bundle-dry ok: $target_app"
}

q4m_swift_stamp() (
  cd "$ROOT"
  {
    print -rl -- "$Q4M_APP_VERSION" "$Q4M_BUNDLE_NAME" "$Q4M_BUNDLE_ID" "$OPENQ4_COMMIT" \
      "$Q4M_DEPS_STAMP" "${Q4M_FEED_URL:-}" "${Q4M_ED_PUBLIC_KEY:-}"
    shasum -a 256 release/**/*(.) app/*.swift \
      app/{build.zsh,tools/*.swift} "$SHARED"/kit/Sources/*.swift \
      "$SHARED"/kit/Resources/Fonts/*(.) docs/design-assets/{q4-background.jpg,q4-logo.png} "$SHARED"/kit/{LICENSE,launcher-sources.list} \
      scripts/q4-metal.zsh "$SHARED"/scripts/{common,sparkle}.zsh "$SHARED"/applauncher/applauncher{.c,_handover.h}
    sha256_of "$sdl_dylib"
    sha256_of "$oal_dylib"
  } | sha256_of -
)

q4m_can_restage() {
  local res="$1/Contents/Resources"
  [[ "${Q4M_BUNDLE:-}" == shared && -n "$2" && -x "$1/Contents/MacOS/FirstStart" &&
     -f "$res/.q4m-swift-stamp" && "$(<"$res/.q4m-swift-stamp")" == "$2" ]] &&
    q4m_launcher_conf 1 | cmp -s - "$res/launcher.conf"
}

cmd_bundle() {
  [[ "$UNAME_S" == Darwin ]] || die "bundle requires macOS (use bundle-dry on Linux)"
  local client="$Q4M_BUILD/openQ4-client_${Q4M_ARCH_TAG}"
  local game="$Q4M_BUILD/content/baseoq4/game_${Q4M_ARCH_TAG}.dylib"
  [[ -f "$game" ]] || game="$Q4M_BUILD/game_${Q4M_ARCH_TAG}.dylib"
  local mod="$Q4M_BUILD/src/renderer/Metal/renderer-mtl_${Q4M_ARCH_TAG}.dylib"
  [[ -f "$mod" ]] || mod="$Q4M_BUILD/renderer-mtl_${Q4M_ARCH_TAG}.dylib"
  local metallib="$Q4M_BUILD/src/renderer/Metal/shaders/q4mtl.metallib"
  local sdl_dylib="$Q4M_DEPS/lib/libSDL3.0.dylib"
  local oal_dylib="$Q4M_DEPS/openal-soft/lib/libopenal.1.dylib"

  [[ -x "$client" ]] || die "missing client binary: $client (run scripts/q4-metal.zsh build first)"
  [[ -f "$game" ]] || die "missing game module: $game"
  [[ -f "$mod" ]] || die "missing renderer module: $mod"
  [[ -f "$metallib" ]] || die "missing metallib: $metallib"
  [[ -f "$sdl_dylib" ]] || die "missing SDL3 dylib: $sdl_dylib"
  [[ -f "$oal_dylib" ]] || die "missing OpenAL Soft dylib: $oal_dylib"
  [[ -f "$Q4M_BUILD/baseoq4/mod.json" ]] || die "missing $Q4M_BUILD/baseoq4/mod.json"

  local app="$Q4M_APP"
  local res="$app/Contents/Resources" fw="$app/Contents/Frameworks"
  local fast=0 stamp="" window=0
  if [[ "${1:-}" == --fast && "${Q4M_BUNDLE:-}" != shared ]]; then
    die "bundle --fast requires Q4M_BUNDLE=shared"
  fi
  if [[ "${Q4M_BUNDLE:-}" == shared && "$Q4M_RELEASE" == 0 && "$Q4M_SIGN_IDENTITY" == - &&
        -z "${Q4M_FIRSTSTART:-}${Q4M_SPARKLE:-}${FIRSTSTART_SPARKLE:-}" ]]; then
    stamp="$(q4m_swift_stamp)"
    if q4m_can_restage "$app" "$stamp" && codesign --verify --deep --strict "$app"; then
      fast=1
      say "fast restage: reusing FirstStart"
    fi
  fi
  if (( ! fast )); then
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$fw" "$res/baseoq4"
    if q4m_put_firststart_darwin "$app"; then
      window=1
    fi
    q4m_write_info_plist "$app" "$window"
    q4m_compile_applauncher "$app"
    q4m_write_launcher_conf "$app" "$window"
    q4m_put_icon "$app"
    q4m_put_licenses "$app"
    if [[ -d "$fw/Sparkle.framework" ]]; then
      q4m_sign_item "$fw/Sparkle.framework/Versions/B/Autoupdate"
      q4m_sign_item "$fw/Sparkle.framework/Versions/B/Updater.app"
      q4m_sign_item "$fw/Sparkle.framework"
    fi
    [[ ! -x "$app/Contents/MacOS/FirstStart" ]] || q4m_sign_item "$app/Contents/MacOS/FirstStart"
    [[ -z "$stamp" ]] || print -r -- "$stamp" > "$res/.q4m-swift-stamp"
  fi

  local src dest hash
  local -a hashes=()
  for src in "$client" "$mod" "$game" "$sdl_dylib" "$oal_dylib"; do
    dest="$fw/${src:t}"
    [[ "$src" != "$client" ]] || dest="$app/Contents/MacOS/${src:t}"
    hash="$(sha256_of "$src") ${src:t}"
    hashes+=("$hash")
    if (( fast )) && [[ -f "$dest" ]] && grep -Fxq "$hash" "$res/.q4m-binaries"; then
      continue
    fi
    install -m 755 "${src:A}" "$dest"
    strip -x "$dest" 2>/dev/null || true
    case "$src" in
      "$client") darwin_normalize_rpaths "$dest" client ;;
      "$game"|"$mod") darwin_normalize_rpaths "$dest" module ;;
      *) install_name_tool -id "@rpath/${src:t}" "$dest" ;;
    esac
    q4m_sign_item "$dest"
  done
  local source_stamp
  source_stamp="$(compute_overlay_stamp)"
  if (( ! fast )) || ! grep -Fxq "$source_stamp" "$res/.q4m-binaries"; then
    q4m_put_source "$app"
  fi
  if [[ -n "$stamp" ]]; then
    local manifest="$source_stamp"$'\n'"${(F)hashes}"
    [[ -f "$res/.q4m-binaries" && "$(<"$res/.q4m-binaries")" == "$manifest" ]] ||
      print -r -- "$manifest" > "$res/.q4m-binaries"
  fi
  rsync -cL "$metallib" "$res/"
  rsync -cL "$Q4M_BUILD"/baseoq4/{mod.json,pak{0,1,2,3}.pk4,zpak_english_awakening.pk4} "$res/baseoq4/"
  mkdir -p "$res/baseoq4/pure-compat"
  rsync -cL "$Q4M_BUILD"/baseoq4/pure-compat/{pak0-0.15.0.pk4,pak0-0.16.0-stock.pk4} "$res/baseoq4/pure-compat/"
  local brain="${Q4M_BOT_BRAIN:-$HOME/datasets/q4-pro-demos/models/q4ntum_brain_v3/q4ntum_brain_v3.bin}"
  local staged="$res/baseoq4/bots/q4ntum_brain_v1.bin"
  if [[ -f "$brain" ]]; then
    [[ "$(sha256_of "$brain")" == cc264650685a07a02e2062400d72fb3b67211bc0004a166c39de7fa2dce65c39 ]] || die "unexpected q4ntum brain digest"
    mkdir -p "${staged:h}"
    rsync -cL "$brain" "$staged"
  elif [[ -n "${Q4M_BOT_BRAIN:-}" ]]; then
    die "missing Q4M_BOT_BRAIN: $brain"
  else
    rm -f "$staged"
  fi
  q4m_write_version_file "$app"
  q4m_sign_item "$app"

  check_macos_target "$app"
  codesign --verify --deep --strict "$app" || die "codesign verification failed for $app"
  plutil -lint -s "$app/Contents/Info.plist" || die "plutil -lint failed for $app/Contents/Info.plist"
  if [[ -n "$stamp" || "${1:-}" == --fast ]]; then
    zsh "$ROOT/scripts/release/quake4-native.zsh" release_check "$app"
  fi
  say "bundle ok: $app"
}

q4m_file_mtime_human() {
  if (( $+builtins[zstat] )); then
    zstat -F '%Y-%m-%d %H:%M' +mtime -- "$1" 2>/dev/null || print unknown
    return 0
  fi
  if [[ "$UNAME_S" == Darwin ]]; then
    stat -f '%Sm' -t '%Y-%m-%d %H:%M' -- "$1" 2>/dev/null || print unknown
  else
    date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null || print unknown
  fi
}

q4m_collect_report_ours() {
  local f=$1 p a app_base="${Q4M_APP:t}"
  p=$(LC_ALL=C awk '
    NR > 200 { exit }
    /^Path:/ { sub(/^Path:[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print; exit }
    match($0, /"procPath"[ \t]*:[ \t]*"[^"]*"/) {
      s = substr($0, RSTART, RLENGTH)
      sub(/^"procPath"[ \t]*:[ \t]*"/, "", s)
      sub(/"$/, "", s)
      gsub(/\\\//, "/", s)
      print s
      exit
    }' "$f" 2>/dev/null || true)
  [[ -n "$p" ]] || return 0
  case "$p" in
    "$Q4M_APP"/*) return 0 ;;
    *.app/*)
      a=${p%%.app/*}; a=${a##*/}.app
      case "$a" in
        "Quake 4 Native.app"|"Quake4Native.app"|"$app_base") return 0 ;;
        *) return 1 ;;
      esac ;;
  esac
  return 0
}

q4m_collect_crash_list() {
  local diag=$1 f sz mt n=0 total=0 max_n=10 max_bytes=5000000 max_file=3000000
  [[ -d "$diag" ]] || return 0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    mt=$(q4m_file_mtime "$f")
    sz=$(q4m_file_size "$f")
    print -r -- "$mt"$'\t'"$sz"$'\t'"$f"
  done < <(find "$diag" -maxdepth 1 -type f \
    \( -name 'openQ4*' -o -name 'FirstStart*' -o -name 'Quake 4 Native*' -o -name 'Quake4*' \) \
    \( -name '*.ips' -o -name '*.crash' -o -name '*.hang' -o -name '*.spin' \) \
    -mtime -7 2>/dev/null || true) | LC_ALL=C sort -t $'\t' -k1,1rn -k3 | while IFS=$'\t' read -r _ sz f; do
    q4m_collect_report_ours "$f" || continue
    if (( n >= max_n )); then
      print -r -- "skip"$'\t'"${f:t} (more than $max_n reports)"
    elif (( sz > max_file )); then
      print -r -- "skip"$'\t'"${f:t} ($(((sz + 999) / 1000)) KB, too large)"
    elif (( total + sz > max_bytes )); then
      print -r -- "skip"$'\t'"${f:t} (over $((max_bytes / 1000000)) MB together)"
    else
      print -r -- "add"$'\t'"$f"
      n=$((n + 1))
      total=$((total + sz))
    fi
  done
}

q4m_collect_session_report() {
  local log=$1
  if [[ ! -f "$log" ]]; then
    print -r -- "No q4-metal.log found."
    return 0
  fi
  LC_ALL=C awk '
    function kv(line, key,    hay, pat, p, rest, i) {
      hay = " " line
      pat = " " key "="
      p = index(hay, pat)
      if (!p) return ""
      rest = substr(hay, p + length(pat))
      if (substr(rest, 1, 1) == "\"") {
        rest = substr(rest, 2)
        i = index(rest, "\"")
        return i ? substr(rest, 1, i - 1) : rest
      }
      sub(/[ \t\r].*/, "", rest)
      return rest
    }
    function num(v) { return (v == "" ? 0 : v + 0) }
    /q4m: device=/ {
      inits++
      s = $0
      sub(/^.*q4m: device=/, "", s)
      sub(/ family=.*/, "", s)
      init_dev = s
      init_mode = kv($0, "mode")
      init_size = kv($0, "size")
      init_samples = kv($0, "samples")
      init_depth = kv($0, "depth")
      init_ring = kv($0, "ring")
      ab = num(kv($0, "alloc_bytes"))
      if (ab > vram_peak_bytes) vram_peak_bytes = ab
      if (ab / 1048576.0 > vram_peak_mb) vram_peak_mb = ab / 1048576.0
      next
    }
    /q4m: pipeline warmup / {
      warmups++
      warm_built = num(kv($0, "built"))
      warm_cached = num(kv($0, "cached"))
      next
    }
    /q4m: stats / {
      sw++
      fr = num(kv($0, "frames")); tot_frames += fr
      fp = num(kv($0, "fps")); fps_sum += fp
      if (sw == 1 || fp < fps_min) fps_min = fp
      if (sw == 1 || fp > fps_max) fps_max = fp
      ga = num(kv($0, "gpu_avg")); gpu_avg_sum += ga
      if (sw == 1 || ga > gpu_avg_max) gpu_avg_max = ga
      gp99 = num(kv($0, "gpu_p99"))
      if (sw == 1 || gp99 > gpu_p99_max) gpu_p99_max = gp99
      gw = num(kv($0, "gpu_worst"))
      if (sw == 1 || gw > gpu_worst_max) gpu_worst_max = gw
      fp50 = num(kv($0, "flip_p50")); flip_p50_sum += fp50
      if (sw == 1 || fp50 > flip_p50_max) flip_p50_max = fp50
      fp99 = num(kv($0, "flip_p99"))
      if (sw == 1 || fp99 > flip_p99_max) flip_p99_max = fp99
      tot_shown += num(kv($0, "shown"))
      tot_dropped += num(kv($0, "dropped"))
      tot_late += num(kv($0, "late"))
      tot_draws += num(kv($0, "draws"))
      pa = num(kv($0, "pso_after_frame1"))
      if (pa > stats_pso_after1) stats_pso_after1 = pa
      ps = num(kv($0, "prog_skip"))
      if (ps > stats_prog_skip) stats_prog_skip = ps
      rh = num(kv($0, "ring_hw"))
      if (rh > ring_hw_max) ring_hw_max = rh
      amb = num(kv($0, "alloc"))
      if (amb > vram_peak_mb) vram_peak_mb = amb
      if (match($0, /alloc=[0-9.]+MB \([0-9]+\)/)) {
        t = substr($0, RSTART, RLENGTH)
        sub(/^[^(]*\(/, "", t); sub(/\)$/, "", t)
        if (t + 0 > vram_peak_bytes) vram_peak_bytes = t + 0
      }
      next
    }
    /q4m: shutdown / {
      shuts++
      shut_frames += num(kv($0, "frames"))
      pa = num(kv($0, "pso_after_frame1"))
      if (pa > shut_pso_after1) shut_pso_after1 = pa
      ps = num(kv($0, "prog_skip"))
      if (ps > shut_prog_skip) shut_prog_skip = ps
      shut_restarts = num(kv($0, "restarts"))
      last_threads = num(kv($0, "presenter_threads"))
      ab = num(kv($0, "alloc_bytes"))
      if (ab > vram_peak_bytes) vram_peak_bytes = ab
      if (ab / 1048576.0 > vram_peak_mb) vram_peak_mb = ab / 1048576.0
      next
    }
    /q4m: (command buffer error|PSO creation failed|mid-frame PSO creation|dynamic ring overflow)/ {
      err_n++
      if (err_n <= 5) err_lines[err_n] = $0
    }
    END {
      if (!inits && !sw && !shuts && !err_n) {
        print "No q4mtl stats recorded in q4-metal.log (enable Debug logging in the launcher for detailed frame stats)."
        exit 0
      }
      print "Quake 4 Native session report (from q4-metal.log)"
      if (inits) {
        printf "Init (%d): device=\"%s\" mode=%s size=%s samples=%s depth=%s ring=%s\n", \
          inits, init_dev, init_mode, init_size, init_samples, init_depth, init_ring
      } else {
        print "Init: none recorded"
      }
      if (warmups) {
        printf "Pipeline warmup (%d): built=%d cached=%d\n", warmups, warm_built, warm_cached
      }
      if (sw) {
        printf "Stats windows: %d (frames=%d, shown=%d, dropped=%d, late=%d, draws=%d)\n", sw, tot_frames, tot_shown, tot_dropped, tot_late, tot_draws
        printf "FPS: avg=%.1f min=%.1f max=%.1f\n", fps_sum / sw, fps_min, fps_max
        printf "GPU ms: avg=%.2f (max_window=%.2f) p99_max=%.2f worst=%.2f\n", gpu_avg_sum / sw, gpu_avg_max, gpu_p99_max, gpu_worst_max
        printf "Flip ms: p50_avg=%.2f (p50_max=%.2f) p99_max=%.2f\n", flip_p50_sum / sw, flip_p50_max, flip_p99_max
        printf "Runtime counters: pso_after_frame1=%d prog_skip=%d ring_hw=%d\n", stats_pso_after1, stats_prog_skip, ring_hw_max
      } else {
        print "Stats windows: 0"
      }
      printf "VRAM peak: %.2f MB (%d bytes)\n", vram_peak_mb, vram_peak_bytes
      if (shuts) {
        printf "Shutdown (%d): frames=%d pso_after_frame1=%d prog_skip=%d restarts=%d presenter_threads=%d\n", \
          shuts, shut_frames, shut_pso_after1, shut_prog_skip, shut_restarts, last_threads
      } else {
        print "Shutdown: none recorded"
      }
      printf "Renderer warnings/errors: %d\n", err_n
      for (i = 1; i <= err_n && i <= 5; i++) print "  " err_lines[i]
    }' "$log"
}

q4m_collect_graphics_settings() {
  local rel f any=0
  for rel in baseoq4/openQ4Config.cfg baseoq4/autoexec.cfg q4base/Quake4Config.cfg q4base/autoexec.cfg; do
    f="$Q4M_HOME/$rel"
    [[ -f "$f" ]] || continue
    any=1
    print -r -- "[$rel]"
    LC_ALL=C awk '
      { sub(/\r$/, "") }
      /^[ \t]*[Ss][Ee][Tt][Aa]?[ \t]+[A-Za-z0-9_]+[ \t]+/ {
        line = $0
        sub(/^[ \t]*[Ss][Ee][Tt][Aa]?[ \t]+/, "", line)
        k = line; sub(/[ \t].*/, "", k)
        v = line; sub(/^[^ \t]+[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
        if (substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"" && length(v) >= 2) {
          v = substr(v, 2, length(v) - 2)
        }
        lk = tolower(k)
        allow = (lk ~ /^r_[a-z0-9_]+$/ || lk ~ /^image_[a-z0-9_]+$/ || \
          lk ~ /^com_maxfps[a-z0-9_]*$/ || lk == "com_fixedtic" || lk == "com_precisetic" || \
          lk == "com_showfps" || lk == "com_videoram" || \
          lk ~ /^in_[a-z0-9_]+$/ || lk ~ /^m_[a-z0-9_]+$/ || \
          lk == "g_fov" || lk == "ui_showgun" || lk == "net_clientmaxrate")
        if (!allow || lk ~ /password|token|cdkey|xpkey|guid/) { skipped++; next }
        if (v ~ /^([+-]?[0-9]+(\.[0-9]+)?|[A-Za-z][A-Za-z0-9_-]{0,31})$/) {
          print k " = " v
          kept++
        } else {
          skipped++
        }
        next
      }
      /[^ \t]/ { skipped++ }
      END {
        if (!kept) print "(no allowlisted cvars found)"
        if (skipped) print "(" skipped " non-allowlisted lines omitted)"
      }' "$f"
    print -r -- ""
  done
  if (( ! any )); then
    print -r -- "none (no openQ4Config.cfg, Quake4Config.cfg, or autoexec.cfg in Q4M_HOME)"
  fi
}

q4m_collect_gpu_errors() {
  local work=$1 skip_sys=$2
  local gpu_hours=2 gpu_lines=50 metal_lines=20 gpu_timeout=60 gpu_grace=5
  local unified_log="${Q4M_COLLECT_UNIFIED_LOG:-/usr/bin/log}"
  print -r -- "GPU errors in macOS unified log, the last $gpu_hours hours (until $(date '+%F %T %z'))"
  if [[ ( "$skip_sys" == 1 || "$UNAME_S" != Darwin ) && -z "${Q4M_COLLECT_UNIFIED_LOG:-}" ]]; then
    print -r -- "skipped (non-macOS or Q4M_COLLECT_SKIP_SYS=1)"
    print -r -- "skipped" >"$work/gpu-summary"
    return 0
  fi
  if [[ ! -x "$unified_log" ]]; then
    print -r -- "not read (no $unified_log)"
    print -r -- "not read (no $unified_log)" >"$work/gpu-summary"
    return 0
  fi
  local pid killer st=0 timedout=0
  "$unified_log" show --last "${gpu_hours}h" --style compact --predicate 'process != "log" AND (eventMessage CONTAINS "IOGPUMetalError"
    OR ((process == "openQ4-client_arm64" OR process == "FirstStart") AND (messageType == error OR messageType == fault)
      AND (sender CONTAINS[c] "metal" OR sender CONTAINS[c] "IOGPU" OR sender CONTAINS[c] "AGX"))
    OR (process == "kernel" AND sender BEGINSWITH "AGX"))' </dev/null >"$work/gpu-log" 2>/dev/null &
  pid=$!
  ( sleep "$gpu_timeout" && : >"$work/gpu-timeout" &&
    { kill "$pid" 2>/dev/null || { rm -f "$work/gpu-timeout"; exit 0; }; } &&
    sleep "$gpu_grace" && kill -KILL "$pid" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
  killer=$!
  wait "$pid" 2>/dev/null || st=$?
  kill -STOP "$killer" 2>/dev/null || true
  pkill -KILL -P "$killer" 2>/dev/null || true
  kill -KILL "$killer" 2>/dev/null || true
  wait "$killer" 2>/dev/null || true
  [[ ! -e "$work/gpu-timeout" ]] || timedout=1
  LC_ALL=C awk -v lines="$gpu_lines" -v mlines="$metal_lines" -v st="$st" -v timedout="$timedout" \
      -v summary="$work/gpu-summary" '
    !/^[0-9][0-9][0-9][0-9]-/ { next }
    { name = $4; sub(/\[.*/, "", name); ours = (name == "openQ4-client_arm64" || name == "FirstStart") }
    name == "kernel" {
      sender = $5; if (sender !~ /^\([A-Za-z0-9_.-]+\)$/) sender = "(AGX)"
      body = $0; for (i = 1; i <= 5; i++) sub(/^[^ ]+ +/, "", body); body = tolower(body)
      kind = body ~ /restart|reset|recover/ ? "GPU restart" : body ~ /fault/ ? "GPU fault" : \
        body ~ /timeout|timed out|hang|stall/ ? "GPU timeout" : body ~ /error|fail/ ? "GPU error" : "other"
      gpu[++g] = $1 " " $2 " " $3 " kernel " sender ": " kind (body ~ /openq4/ ? ", names openQ4" : "")
      next
    }
    /IOGPUMetalError/ {
      if (!ours) { other++; next }
      pid = $4; sub(/^[^[]*\[/, "", pid); sub(/:.*/, "", pid)
      key = name " (pid " pid ")"
      if (!(key in n)) { order[++keys] = key; first[key] = $1 " " $2 }
      n[key]++; last[key] = $1 " " $2; total++
    }
    !ours { next }
    /IOGPUMetalError/ { gpu[++g] = $0; next }
    { metal[++m] = $0 }
    END {
      if (timedout) print "(the query ran out of time: partial output)"
      else if (st) print "(the query failed, status " st ")"
      s = "IOGPUMetalError: " (total + 0) " in Quake 4 Native"
      if (other) s = s ", " other " in other apps"
      print s; print s >summary
      for (i = 1; i <= keys; i++) print "  " order[i] ": " n[order[i]] ", " first[order[i]] " to " last[order[i]]
      print ""
      print "Last " lines " GPU error and AGX driver lines:"
      if (!g) print "  none"
      for (i = (g > lines ? g - lines + 1 : 1); i <= g; i++) print gpu[i]
      print ""
      print "Last " mlines " other Metal errors in Quake 4 Native (" (m + 0) " total):"
      if (!m) print "  none"
      for (i = (m > mlines ? m - mlines + 1 : 1); i <= m; i++) print metal[i]
    }' "$work/gpu-log"
}

q4m_collect_player_names() {
  local rel f
  for rel in baseoq4/openQ4Config.cfg baseoq4/autoexec.cfg q4base/Quake4Config.cfg q4base/autoexec.cfg; do
    f="$Q4M_HOME/$rel"
    [[ -f "$f" ]] || continue
    LC_ALL=C awk '
      { sub(/\r$/, "") }
      /^[ \t]*[Ss][Ee][Tt][Aa]?[ \t]+([Uu][Ii]_)?[Nn][Aa][Mm][Ee][ \t]+/ {
        line = $0
        sub(/^[ \t]*[Ss][Ee][Tt][Aa]?[ \t]+([Uu][Ii]_)?[Nn][Aa][Mm][Ee][ \t]+/, "", line)
        sub(/[ \t]+$/, "", line)
        if (substr(line, 1, 1) == "\"" && substr(line, length(line), 1) == "\"" && length(line) >= 2) {
          line = substr(line, 2, length(line) - 2)
        }
        if (length(line) >= 2) print line
        stripped = line
        gsub(/\^[Cc][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]/, "", stripped)
        gsub(/\^[0-9A-Za-z]/, "", stripped)
        gsub(/^[ \t]+|[ \t]+$/, "", stripped)
        if (length(stripped) >= 2 && stripped != line) print stripped
      }' "$f"
  done | LC_ALL=C awk '
    { l = tolower($0) }
    length($0) >= 2 && l !~ /^(admin|user|users|mac|test|game|guest|root|home|apple|steam|shared|quake|quake4|openq4|metal|native|player|layer|async|error|frame|stats|window|console)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq
}

q4m_collect_redact() {
  local hosts_long=$1 hosts_short=$2 users_file=$3 full_name=$4 players_long=$5 players_short=$6 drop_chat=${7:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q4M_R_HOME="$hpath" Q4M_R_FULLNAME="$full_name" \
  LC_ALL=C awk -v hlong="$hosts_long" -v hshort="$hosts_short" -v ufile="$users_file" \
      -v plong="$players_long" -v pshort="$players_short" -v dropchat="$drop_chat" '
    function rep(s, w, r, whole,    ls, lw, res, p, n, before, after, last) {
      if (w == "") return s
      ls = tolower(s); lw = tolower(w); n = length(lw); res = ""; last = ""
      while ((p = index(ls, lw)) > 0) {
        before = p > 1 ? substr(ls, p - 1, 1) : last
        after = substr(ls, p + n, 1)
        if (!whole || (before !~ /[a-z0-9_]/ && after !~ /[a-z0-9_]/))
          res = res substr(s, 1, p - 1) r
        else
          res = res substr(s, 1, p - 1 + n)
        last = substr(ls, p + n - 1, 1)
        s = substr(s, p + n); ls = substr(ls, p + n)
      }
      return res s
    }
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/) return 1
      if (s ~ /\^[07](\^[0-9A-Za-z])?[ \t]*:[ \t]/) return 1
      if (s ~ /^[ \t]*(\^[Cc][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]|\^[0-9A-Za-z])?\([^)]+\)([ \t]*\([^)]+\))?[ \t]*(\^[0-9A-Za-z])?:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team|sayteam|tell|tell_target|tell_attacker)[ \t]+/) return 1
      return 0
    }
    function secrets(s,    ls, res, p, q, matched) {
      ls = tolower(s); res = ""
      while (match(ls, secret_key)) {
        p = RSTART + RLENGTH - 1
        q = substr(s, p, 1)
        res = res substr(s, 1, p); s = substr(s, p + 1); ls = substr(ls, p + 1)
        matched = 0
        if (q == "\"") matched = match(ls, /^[^"]*/)
        else if (q == "\047") matched = match(ls, /^[^\047]*/)
        else matched = match(ls, secret_value)
        if (matched) {
          res = res "REDACTED"; s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
      }
      return res s
    }
    function qsecrets(s,    ls, res, p) {
      ls = tolower(s); res = ""
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(net_serverremoteconsolepassword|rconpassword|g_password|password|cdkey|xpkey|token)[ \t]+/)) {
        p = RSTART + RLENGTH - 1
        res = res substr(s, 1, p); s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (substr(s, 1, 1) == "\"") {
          if (match(s, /^"[^"]*"/)) {
            res = res "\"REDACTED\""; s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
          }
        } else if (match(s, /^[^ \t;"]+/)) {
          res = res "REDACTED"; s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
      }
      return res s
    }
    function valid_ipv4(m,    a, n, i) {
      n = split(m, a, ".")
      if (n != 4) return 0
      for (i = 1; i <= 4; i++) if (a[i] + 0 > 255) return 0
      return 1
    }
    function ipv4(s,    out, pre, m, rest) {
      out = ""
      while (match(s, /[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?/)) {
        pre = substr(s, 1, RSTART - 1); m = substr(s, RSTART, RLENGTH); rest = substr(s, RSTART + RLENGTH)
        if (!valid_ipv4(m) || m == "127.0.0.1" || tolower(" " pre) ~ /[^a-z](version|ver|v)[:= ]*$/ || pre ~ /[0-9.]$/ || rest ~ /^[0-9.]/)
          out = out pre m
        else
          out = out pre "IP"
        s = rest
      }
      return out s
    }
    function ipv6(s,    out, pre, m, rest, nc, t) {
      out = ""
      while (match(s, /[0-9A-Fa-f:]*:[0-9A-Fa-f:]*/)) {
        pre = substr(s, 1, RSTART - 1); m = substr(s, RSTART, RLENGTH); rest = substr(s, RSTART + RLENGTH)
        if (pre ~ /[A-Za-z0-9_.]$/ && match(m, /^[0-9A-Fa-f]*:/) && substr(m, RLENGTH + 1, 1) != ":") {
          pre = pre substr(m, 1, RLENGTH)
          m = substr(m, RLENGTH + 1)
        }
        t = m; nc = gsub(/:/, ":", t)
        if ((index(m, "::") || nc >= 4) && m ~ /[0-9A-Fa-f]/ && pre !~ /[A-Za-z0-9_.]$/ && rest !~ /^[A-Za-z0-9_]/)
          out = out pre "IP"
        else
          out = out pre m
        s = rest
      }
      return out s
    }
    BEGIN {
      secret_key = "(net_serverremoteconsolepassword|password|rconpassword|g_password|cdkey|xpkey|passwd|pwd|token|ticket|session|secret|" \
        "crashreporterkey|deviceidentifierforvendor|bootsessionuuid|sleepwakeuuid)[\"\047]?[ \t]*[:=][ \t]*[\"\047]?"
      secret_value = "^[^\"\047&,; \t}]+"
      home = ENVIRON["Q4M_R_HOME"]
      fullname = ENVIRON["Q4M_R_FULLNAME"]
      split("admin user users mac test game guest root home apple steam shared quake quake4 openq4 metal native", w, " ")
      for (i in w) common[w[i]] = 1
      nu = 0; while ((getline l < ufile) > 0) if (l != "") users[++nu] = l
      nl = 0; while ((getline l < hlong) > 0) if (l != "") lit[++nl] = l
      ns = 0; while ((getline l < hshort) > 0) if (l != "") sh[++ns] = l
      npl = 0; while ((getline l < plong) > 0) if (l != "") plit[++npl] = l
      nps = 0; while ((getline l < pshort) > 0) if (l != "") psh[++nps] = l
    }
    {
      line = tolower($0)
      if (line ~ /serial number|hardware uuid|provisioning udid/) next
      if (dropchat && is_chat($0)) next
      s = $0
      if (home != "" && home != "/") {
        s = rep(s, home, "~", 0)
        hesc = home; gsub(/\//, "\\/", hesc)
        if (hesc != home) s = rep(s, hesc, "~", 0)
      }
      gsub("/Users/[^/ \"\047<>:]+", "/Users/USER", s)
      gsub("/home/[^/ \"\047<>:]+", "/home/USER", s)
      gsub("\\\\/Users\\\\/[^\\\\/ \"\047<>:]+", "\\/Users\\/USER", s)
      gsub("\\\\/home\\\\/[^\\\\/ \"\047<>:]+", "\\/home\\/USER", s)
      for (i = 1; i <= nu; i++) {
        if (length(users[i]) >= 2 && !(tolower(users[i]) in common)) s = rep(s, users[i], "USER", 1)
      }
      if (length(fullname) >= 3) s = rep(s, fullname, "NAME", 1)
      for (i = 1; i <= npl; i++) s = rep(s, plit[i], "PLAYER", 0)
      for (i = 1; i <= nps; i++) s = rep(s, psh[i], "PLAYER", 1)
      for (i = 1; i <= nl; i++) s = rep(s, lit[i], "HOST", 0)
      for (i = 1; i <= ns; i++) s = rep(s, sh[i], "HOST", 1)
      gsub(/7656119[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/, "STEAMID", s)
      gsub(/\[U:1:[0-9]+\]/, "[U:1:STEAMID]", s)
      gsub(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)?/, "REDACTED", s)
      s = secrets(s)
      s = qsecrets(s)
      gsub(/[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z][A-Za-z]+/, "EMAIL", s)
      gsub(/[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]/, "MAC-ADDRESS", s)
      s = ipv4(s)
      s = ipv6(s)
      print s
    }'
}

q4m_collect_leak_check() {
  local file=$1 hosts_long=$2 hosts_short=$3 users_file=$4 full_name=$5 players_long=$6 players_short=$7 check_chat=${8:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q4M_R_HOME="$hpath" Q4M_R_FULLNAME="$full_name" \
  LC_ALL=C awk -v hlong="$hosts_long" -v hshort="$hosts_short" -v ufile="$users_file" \
      -v plong="$players_long" -v pshort="$players_short" -v chkchat="$check_chat" '
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/) return 1
      if (s ~ /\^[07](\^[0-9A-Za-z])?[ \t]*:[ \t]/) return 1
      if (s ~ /^[ \t]*(\^[Cc][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]|\^[0-9A-Za-z])?\([^)]+\)([ \t]*\([^)]+\))?[ \t]*(\^[0-9A-Za-z])?:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team|sayteam|tell|tell_target|tell_attacker)[ \t]+/) return 1
      return 0
    }
    function has_word(s, w,    ls, lw, p, n, before, after, last) {
      if (w == "") return 0
      ls = tolower(s); lw = tolower(w); n = length(lw); last = ""
      while ((p = index(ls, lw)) > 0) {
        before = p > 1 ? substr(ls, p - 1, 1) : last
        after = substr(ls, p + n, 1)
        if (before !~ /[a-z0-9_]/ && after !~ /[a-z0-9_]/) return 1
        last = substr(ls, p + n - 1, 1)
        ls = substr(ls, p + n)
      }
      return 0
    }
    function valid_ipv4(m,    a, n, i) {
      n = split(m, a, ".")
      if (n != 4) return 0
      for (i = 1; i <= 4; i++) if (a[i] + 0 > 255) return 0
      return 1
    }
    function has_ipv4(s,    pre, m, rest) {
      while (match(s, /[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?/)) {
        pre = substr(s, 1, RSTART - 1); m = substr(s, RSTART, RLENGTH); rest = substr(s, RSTART + RLENGTH)
        if (valid_ipv4(m) && m != "127.0.0.1" && tolower(" " pre) !~ /[^a-z](version|ver|v)[:= ]*$/ && pre !~ /[0-9.]$/ && rest !~ /^[0-9.]/) return 1
        s = rest
      }
      return 0
    }
    function has_ipv6(s,    pre, m, rest, nc, t) {
      while (match(s, /[0-9A-Fa-f:]*:[0-9A-Fa-f:]*/)) {
        pre = substr(s, 1, RSTART - 1); m = substr(s, RSTART, RLENGTH); rest = substr(s, RSTART + RLENGTH)
        if (pre ~ /[A-Za-z0-9_.]$/ && match(m, /^[0-9A-Fa-f]*:/) && substr(m, RLENGTH + 1, 1) != ":") {
          pre = pre substr(m, 1, RLENGTH)
          m = substr(m, RLENGTH + 1)
        }
        t = m; nc = gsub(/:/, ":", t)
        if ((index(m, "::") || nc >= 4) && m ~ /[0-9A-Fa-f]/ && pre !~ /[A-Za-z0-9_.]$/ && rest !~ /^[A-Za-z0-9_]/) return 1
        s = rest
      }
      return 0
    }
    function has_unredacted_secret(s,    ls, p, q, v, matched) {
      ls = tolower(s)
      while (match(ls, /(net_serverremoteconsolepassword|password|rconpassword|g_password|cdkey|xpkey|token)["\047]?[ \t]*[:=][ \t]*["\047]?/)) {
        p = RSTART + RLENGTH - 1
        q = substr(s, p, 1)
        s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (q == "\"" || q == "\047") {
          matched = (q == "\"") ? match(s, /^[^"]*/) : match(s, /^[^\047]*/)
          if (matched) {
            v = substr(s, 1, RLENGTH)
            if (v != "" && v != "REDACTED") return 1
            s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
          }
        } else if (match(s, /^[^"\047&,; \t}]+/)) {
          v = substr(s, 1, RLENGTH)
          if (v != "REDACTED") return 1
          s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
      }
      return 0
    }
    function has_unredacted_qsecret(s,    ls, p, v) {
      ls = tolower(s)
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(net_serverremoteconsolepassword|rconpassword|g_password|password|cdkey|xpkey|token)[ \t]+/)) {
        p = RSTART + RLENGTH - 1
        s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (substr(s, 1, 1) == "\"") {
          if (match(s, /^"[^"]*"/)) {
            v = substr(s, 2, RLENGTH - 2)
            if (v != "" && v != "REDACTED") return 1
            s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
          }
        } else if (match(s, /^[^ \t;"]+/)) {
          v = substr(s, 1, RLENGTH)
          if (v != "REDACTED") return 1
          s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
      }
      return 0
    }
    BEGIN {
      home = ENVIRON["Q4M_R_HOME"]
      fullname = ENVIRON["Q4M_R_FULLNAME"]
      nu = 0; while ((getline l < ufile) > 0) if (l != "") users[++nu] = l
      nl = 0; while ((getline l < hlong) > 0) if (l != "") lit[++nl] = l
      ns = 0; while ((getline l < hshort) > 0) if (l != "") sh[++ns] = l
      npl = 0; while ((getline l < plong) > 0) if (l != "") plit[++npl] = l
      nps = 0; while ((getline l < pshort) > 0) if (l != "") psh[++nps] = l
      leaked = 0
    }
    {
      s = $0
      if (home != "" && home != "/") {
        if (index(s, home "/") > 0) { leaked = 1; exit 1 }
        hesc = home; gsub(/\//, "\\/", hesc)
        if (hesc != home && index(s, hesc "\\/") > 0) { leaked = 1; exit 1 }
      }
      for (i = 1; i <= nu; i++) {
        if (users[i] != "USER" && (index(s, "/Users/" users[i] "/") > 0 || index(s, "/home/" users[i] "/") > 0 || index(s, "\\/Users\\/" users[i] "\\/") > 0 || index(s, "\\/home\\/" users[i] "\\/") > 0)) { leaked = 1; exit 1 }
      }
      clean = s
      gsub(/HOST|NAME|PLAYER|USER|STEAMID|REDACTED|EMAIL|MAC-ADDRESS|IP/, "", clean)
      lclean = tolower(clean)
      for (i = 1; i <= nl; i++) if (index(lclean, tolower(lit[i])) > 0) { leaked = 1; exit 1 }
      for (i = 1; i <= ns; i++) if (has_word(clean, sh[i])) { leaked = 1; exit 1 }
      for (i = 1; i <= npl; i++) if (index(lclean, tolower(plit[i])) > 0) { leaked = 1; exit 1 }
      for (i = 1; i <= nps; i++) if (has_word(clean, psh[i])) { leaked = 1; exit 1 }
      if (length(fullname) >= 3 && has_word(clean, fullname)) { leaked = 1; exit 1 }
      if (s ~ /7656119[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/) { leaked = 1; exit 1 }
      if (s ~ /\[U:1:[0-9]+\]/) { leaked = 1; exit 1 }
      if (s ~ /eyJ[A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-]/) { leaked = 1; exit 1 }
      if (s ~ /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z][A-Za-z]+/) { leaked = 1; exit 1 }
      if (s ~ /[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]/) { leaked = 1; exit 1 }
      if (has_unredacted_secret(s)) { leaked = 1; exit 1 }
      if (has_unredacted_qsecret(s)) { leaked = 1; exit 1 }
      if (has_ipv4(s)) { leaked = 1; exit 1 }
      if (has_ipv6(s)) { leaked = 1; exit 1 }
      if (chkchat && is_chat(s)) { leaked = 1; exit 1 }
    }
    END { exit leaked }' "$file"
}

q4m_collect_add_log() {
  local src=$1 dest_file=$2 max_bytes=$3 hdr_lines=$4 hosts_long=$5 hosts_short=$6 users_file=$7 full_name=$8 players_long=$9 players_short=${10} drop_chat=${11:-0}
  local sz
  [[ -f "$src" ]] || return 0
  mkdir -p "${dest_file:h}"
  sz=$(q4m_file_size "$src")
  if (( sz > max_bytes )); then
    {
      if (( hdr_lines > 0 )); then
        head -n "$hdr_lines" "$src" || true
        print -r -- "[Quake 4 Native: trimmed to header + last $((max_bytes / 1000000)) MB of ${src:t}]"
      else
        print -r -- "[Quake 4 Native: only the last $((max_bytes / 1000000)) MB of ${src:t}]"
      fi
      tail -c "$max_bytes" "$src" | LC_ALL=C awk 'NR > 1'
    } | q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$drop_chat" >"$dest_file"
  else
    q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$drop_chat" <"$src" >"$dest_file"
  fi
}

cmd_collect_logs() {
  setopt localtraps
  local dest="${1:-${HOME:-}/Desktop}"
  local name="Quake-4-Native-logs-$(date +%Y-%m-%d-%H%M)"
  local work
  work=$(mktemp -d "${TMPDIR:-/tmp}/q4m-collect.XXXXXX") || die "could not create temporary directory"
  trap "rm -rf -- ${(q)work}" EXIT
  trap "rm -rf -- ${(q)work}; exit 130" INT
  trap "rm -rf -- ${(q)work}; exit 143" TERM

  local out="$work/$name"
  mkdir -p "$out/logs" "$out/crash-reports"

  local diag_dir="${Q4M_DIAG_DIR:-${HOME:-}/Library/Logs/DiagnosticReports}"
  local skip_sys="${Q4M_COLLECT_SKIP_SYS:-0}"
  local cur_user="${Q4M_COLLECT_USER:-${USER:-}}"
  local id_user
  id_user=$(id -un 2>/dev/null || true)
  local full_name="${Q4M_COLLECT_FULLNAME:-}"
  if [[ -z "$full_name" && "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
    full_name=$(id -F 2>/dev/null || true)
  fi

  local users_file="$work/users" hosts_long="$work/hosts-long" hosts_short="$work/hosts-short"
  local players_long="$work/players-long" players_short="$work/players-short"
  {
    [[ -z "$cur_user" ]] || print -r -- "$cur_user"
    [[ -z "$id_user" ]] || print -r -- "$id_user"
  } | sort -u >"$users_file"

  q4m_collect_player_names >"$work/players"
  LC_ALL=C awk 'length($0) >= 4' "$work/players" >"$players_long"
  LC_ALL=C awk 'length($0) < 4' "$work/players" >"$players_short"

  {
    [[ -z "${Q4M_COLLECT_HOSTNAME:-}" ]] || print -r -- "$Q4M_COLLECT_HOSTNAME"
    if [[ "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
      scutil --get ComputerName 2>/dev/null || true
      scutil --get LocalHostName 2>/dev/null || true
      scutil --get HostName 2>/dev/null || true
    fi
    hostname -s 2>/dev/null || true
    hostname 2>/dev/null || true
  } | tr -d '\r' | LC_ALL=C awk '
    { l = tolower($0); sub(/\.local$/, "", l); gsub(/-/, " ", l) }
    length($0) >= 2 && l !~ /^(mac|imac|macbook|macbook air|macbook pro|mac mini|mac studio|mac pro|localhost)( [0-9]+)?$/ &&
    l !~ /^(admin|user|users|test|game|guest|root|home|apple|steam|shared|quake|quake4|openq4|metal|native)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq >"$work/hosts"
  LC_ALL=C awk 'length($0) >= 4' "$work/hosts" >"$hosts_long"
  LC_ALL=C awk 'length($0) < 4' "$work/hosts" >"$hosts_short"

  local f
  for f in "$Q4M_LOGS/q4-metal.log" "$Q4M_LOGS/q4-metal.log.1" "$Q4M_LOGS/q4-metal.log.2" "$Q4M_LOGS/q4-metal.log.3" "$Q4M_LOGS/q4-metal.log.4"; do
    q4m_collect_add_log "$f" "$out/logs/${f:t}" 5000000 20 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1
  done
  for f in "$Q4M_LOGS/q4-flip-trace.log" "$Q4M_LOGS/q4-flip-trace.log.1" "$Q4M_LOGS/q4-flip-trace.log.2" "$Q4M_LOGS/q4-flip-trace.log.3" "$Q4M_LOGS/q4-flip-trace.log.4"; do
    q4m_collect_add_log "$f" "$out/logs/${f:t}" 5000000 5 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0
  done
  q4m_collect_add_log "$Q4M_HOME/baseoq4/qconsole.log" "$out/logs/qconsole.log" 5000000 0 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1
  q4m_collect_add_log "$Q4M_HOME/q4base/qconsole.log" "$out/logs/q4base-qconsole.log" 5000000 0 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1

  [[ ! -f "$Q4M_PREFS_CONF" ]] || q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$Q4M_PREFS_CONF" >"$out/prefs.conf"
  [[ ! -f "$Q4M_SOURCE_CONF" ]] || q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$Q4M_SOURCE_CONF" >"$out/source.conf"
  local ver_file=""
  if [[ -f "$Q4M_APP/Contents/Resources/VERSION" ]]; then
    ver_file="$Q4M_APP/Contents/Resources/VERSION"
  fi
  [[ -z "$ver_file" ]] || q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$ver_file" >"$out/VERSION"

  q4m_collect_session_report "$Q4M_LOGS/q4-metal.log" | q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/session-report.txt"
  q4m_collect_graphics_settings | q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/game-graphics-settings.txt"

  q4m_collect_crash_list "$diag_dir" >"$work/crash-list"
  : >"$work/crash-index"
  local kind payload zbase csz cts
  while IFS=$'\t' read -r kind payload; do
    case "$kind" in
      add)
        zbase=$(print -r -- "${payload:t}" | q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0)
        q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$payload" >"$out/crash-reports/$zbase"
        csz=$(q4m_file_size "$payload")
        cts=$(q4m_file_mtime_human "$payload")
        print -r -- "  $zbase ($cts, $(((csz + 999) / 1000)) KB)" >>"$work/crash-index" ;;
      skip)
        print -r -- "  left out: $payload" >>"$work/crash-index" ;;
    esac
  done <"$work/crash-list"

  q4m_collect_gpu_errors "$work" "$skip_sys" | q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/gpu-errors.txt"

  local plist="$Q4M_APP/Contents/Info.plist"
  local exe_name="openQ4-client_${Q4M_ARCH_TAG}"
  {
    print -r -- "Quake 4 Native logs, collected $(date '+%F %T %z')"
    if [[ -f "$plist" ]]; then
      local pver pbuild
      pver=$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\([^<]*\)<\/string>.*/\1/p' "$plist" | head -1 || true)
      pbuild=$(sed -n 's/.*<key>CFBundleVersion<\/key><string>\([^<]*\)<\/string>.*/\1/p' "$plist" | head -1 || true)
      print -r -- "App Info.plist: version ${pver:-?} (${pbuild:-?})"
    else
      print -r -- "App Info.plist: not found"
    fi
    if [[ -n "$ver_file" ]]; then
      print -r -- "VERSION: $(tr -s '\n' ' ' <"$ver_file" 2>/dev/null || true)"
    else
      print -r -- "VERSION: none"
    fi
    print -r -- "Bundle: $([[ -d "$Q4M_APP" ]] && print present || print absent), exe=$([[ -x "$Q4M_APP/Contents/MacOS/$exe_name" ]] && print yes || print no), FirstStart=$([[ -x "$Q4M_APP/Contents/MacOS/FirstStart" ]] && print yes || print no), metallib=$([[ -f "$Q4M_APP/Contents/Resources/q4mtl.metallib" ]] && print yes || print no)"
    print -r -- "Data: ready=$(q4m_has_data "$Q4M_CURRENT" && print 1 || print 0), source=$(q4m_conf_get source), label=$(q4m_conf_get source_label)"
    print -r -- "Prefs: metal_hud=$(q4m_pref_get metal_hud), fps=$(q4m_pref_get fps), skip_launcher=$(q4m_pref_get skip_launcher), debug_logging=$(q4m_pref_get debug_logging)"
    if [[ "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
      if [[ -d "$Q4M_APP" ]]; then
        local cs
        if cs=$(codesign --verify --deep --strict "$Q4M_APP" 2>&1); then
          print -r -- "Signature (codesign --verify --deep --strict): valid"
        else
          print -r -- "Signature (codesign --verify --deep --strict): invalid: $(print -r -- "$cs" | head -5 | tr '\n' ' ')"
        fi
      fi
      local model brand p0 p1 mem_gb macos_ver macos_build
      model=$(sysctl -n hw.model 2>/dev/null || print unknown)
      brand=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || print unknown)
      p0=$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || print ?)
      p1=$(sysctl -n hw.perflevel1.physicalcpu 2>/dev/null || print ?)
      mem_gb=$(sysctl -n hw.memsize 2>/dev/null | LC_ALL=C awk '{ printf "%d", $1 / 1073741824 }' || print ?)
      macos_ver=$(sw_vers -productVersion 2>/dev/null || print ?)
      macos_build=$(sw_vers -buildVersion 2>/dev/null || print ?)
      print -r -- "Mac: $model, $brand (${p0}+${p1} cores), ${mem_gb} GB, macOS $macos_ver ($macos_build)"
      local mem_info
      mem_info=$(LC_ALL=C /usr/sbin/sysctl kern.memorystatus_vm_pressure_level kern.memorystatus_level vm.swapusage 2>/dev/null | LC_ALL=C awk '
        function mb(v,    u) { u = substr(v, length(v)); v += 0; return int((u == "G" ? v * 1024 : (u == "K" ? v / 1024 : v)) + 0.5) }
        $1 == "kern.memorystatus_vm_pressure_level:" && $2 ~ /^[0-9]+$/ { p = ($2 == 1 ? "normal" : ($2 == 2 ? "warning" : ($2 == 4 ? "critical" : "level " $2))) }
        $1 == "kern.memorystatus_level:" && $2 ~ /^[0-9]+$/ { f = $2 }
        $1 == "vm.swapusage:" { for (i = 2; i + 2 <= NF; i++) if ($(i + 1) == "=" && $(i + 2) ~ /^[0-9.]+[KMG]?$/) s[$i] = mb($(i + 2)) }
        END { printf "pressure %s%s, swap %s\n", (p == "" ? "unknown" : p), (f == "" ? "" : " (" f "% free)"),
          (("used" in s) && ("total" in s) ? s["used"] " MB used of " s["total"] " MB" : "unknown") }' || print unknown)
      print -r -- "Memory now: $mem_info"
      print -r -- "Free space: $(df -h "${HOME:-/}" 2>/dev/null | LC_ALL=C awk 'NR == 2 { print $4 " of " $2 }' || print unknown)"
      system_profiler SPDisplaysDataType 2>/dev/null | LC_ALL=C awk '
        function out() {
          if (name != "") print "Display: " name (type != "" ? " (" type ")" : "") ", " res (ui != "" ? ", looks like " ui : "") (main ? ", main" : "")
          name = type = res = ui = ""; main = 0
        }
        /^ *$/ { next }
        { i = match($0, /[^ ]/); line = substr($0, i) }
        line == "Displays:" { out(); d = i; next }
        d && i <= d { out(); d = 0 }
        d && line ~ /:$/ { out(); name = substr(line, 1, length(line) - 1); next }
        d && sub(/^Display Type: /, "", line) { type = line }
        d && sub(/^Resolution: /, "", line) { res = line }
        d && sub(/^UI Looks like: /, "", line) { ui = line }
        d && line == "Main Display: Yes" { main = 1 }
        END { out() }' || true
    else
      print -r -- "System probes: skipped (non-macOS or Q4M_COLLECT_SKIP_SYS=1)"
    fi
    if [[ -z "${Q4M_SCREEN_LIMIT:-}" ]]; then
      print -r -- "Display limit now: not known (Collect Logs ran without the app, which reads it)"
    else
      print -r -- "$Q4M_SCREEN_LIMIT" | LC_ALL=C awk '
        NR == 1 && NF == 3 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+\.[0-9]$/ && $3 ~ /^[0-9]+\.[0-9]$/ { ok = 1; f = $1; lo = $2; hi = $3 }
        END {
          if (ok && NR == 1) printf "Display limit now (macOS, the main screen): %d fps, refresh interval %s-%s ms\n", f, lo, hi
          else print "Display limit now: not known (not in the form the app passes)"
        }'
    fi
    print -r -- ""
    print -r -- "Crash reports of the last 7 days (newest first; in crash-reports/):"
    if [[ -s "$work/crash-index" ]]; then
      cat "$work/crash-index"
    else
      print -r -- "  none"
    fi
    print -r -- ""
    print -r -- "GPU errors of the last 2 hours (in gpu-errors.txt):"
    print -r -- "  $(cat "$work/gpu-summary" 2>/dev/null || print 'not read')"
    if [[ "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
      print -r -- ""
      print -r -- "Running Quake 4 Native processes (name only):"
      ps -axww -o pid=,etime=,rss=,comm= 2>/dev/null | LC_ALL=C awk '/openQ4-client|FirstStart|Quake 4 Native|steam_osx/ && !/awk|collect-logs/' || true
    fi
  } 2>&1 | q4m_collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/system-info.txt"

  : >"$work/leaks"
  local rel chk_chat
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    f="$out/$rel"
    chk_chat=0
    case "$rel" in
      logs/q4-metal.log|logs/q4-metal.log.[1-4]|logs/qconsole.log|logs/q4base-qconsole.log) chk_chat=1 ;;
    esac
    if ! q4m_collect_leak_check "$f" "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$chk_chat"; then
      rm -f "$f"
      print -r -- "$rel" >>"$work/leaks"
    fi
  done < <(cd "$out" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)

  if [[ -s "$work/leaks" ]]; then
    {
      print -r -- "Left out: a private value or leak pattern remained in these files after redaction"
      sed 's/^/  /' "$work/leaks"
    } >"$out/left-out.txt"
  fi

  whence -p zip >/dev/null || die "zip is not on the PATH"
  mkdir -p "$dest" 2>/dev/null || true
  local zip_path="$dest/$name.zip"
  ( cd "$work" && zip -q -r -X "$name.zip" "$name" ) || die "could not create log zip"
  if ! mv -f "$work/$name.zip" "$zip_path" 2>/dev/null; then
    local fallback="$Q4M_LOGS"
    if [[ "$Q4M_LOGS" == "$Q4M_WORK/logs" && -z "${QOM_LOGS:-}" && -z "${QL_LOGS:-}" && "$UNAME_S" == Darwin ]]; then
      fallback="${HOME:-}/Library/Logs/Quakes on Mac"
    fi
    mkdir -p "$fallback" 2>/dev/null || die "could not write log zip to $dest or $fallback"
    zip_path="$fallback/$name.zip"
    mv -f "$work/$name.zip" "$zip_path" || die "could not write log zip to $zip_path"
  fi
  print -r -- "$zip_path"
}

cmd_play() {
  [[ "$UNAME_S" == Darwin ]] || die "play requires macOS"
  [[ -d "$Q4M_APP" ]] || die "missing bundle $Q4M_APP: run scripts/q4-metal.zsh bundle first"
  open -n -a "$Q4M_APP" --args "$@"
}

cmd_stop() {
  local bin="$Q4M_APP/Contents/MacOS/openQ4-client_${Q4M_ARCH_TAG}"
  local -a pids=()
  pids=(${(f)"$(ps -axww -o pid=,command= 2>/dev/null | awk -v b="$bin" 'index($0, b) > 0 { print $1 }' || true)"})
  if (( $#pids == 0 )); then
    say "not running"
    return 0
  fi
  kill "${pids[@]}" 2>/dev/null || true
  say "stopped pid(s): $pids"
}

q4m_probe_metal_device() {
  [[ "$UNAME_S" == Darwin ]] || die "metal-probe requires macOS"
  local probe_dir="${RUNNER_TEMP:-$Q4M_WORK/build}"
  mkdir -p "$probe_dir"
  local probe_m="$probe_dir/q4m_metal_probe.m"
  local probe_bin="$probe_dir/q4m_metal_probe"
  cat <<'OBJC' > "$probe_m"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <sys/sysctl.h>

int main(void) {
  @autoreleasepool {
    int hv_vmm = -1;
    size_t hv_len = sizeof(hv_vmm);
    if (sysctlbyname("kern.hv_vmm_present", &hv_vmm, &hv_len, NULL, 0) != 0) {
      hv_vmm = -1;
    }
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    const char *name = (dev && dev.name) ? dev.name.UTF8String : "nil";
    int has_dev = dev ? 1 : 0;
    int apple7 = (dev && [dev supportsFamily:MTLGPUFamilyApple7]) ? 1 : 0;
    int metal3 = (dev && [dev supportsFamily:MTLGPUFamilyMetal3]) ? 1 : 0;
    int bc = (dev && dev.supportsBCTextureCompression) ? 1 : 0;
    int is_paravirt = (dev && dev.name && [dev.name hasPrefix:@"Apple Paravirtual"]) ? 1 : 0;
    int metal3_ready = (has_dev && apple7 && metal3 && bc) ? 1 : 0;
    printf("hv_vmm=%d\n", hv_vmm);
    printf("device=%s\n", name);
    printf("has_device=%d\n", has_dev);
    printf("is_paravirtual=%d\n", is_paravirt);
    printf("apple7=%d\n", apple7);
    printf("metal3=%d\n", metal3);
    printf("bc=%d\n", bc);
    printf("metal3_ready=%d\n", metal3_ready);
  }
  return 0;
}
OBJC
  clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation -framework Metal "$probe_m" -o "$probe_bin"
  "$probe_bin"
}

q4m_probe_field() {
  local probe_out="$1" key="$2"
  print -r -- "$probe_out" | awk -F= -v k="$key" '$1 == k { print substr($0, length(k) + 2); exit }'
}

q4m_is_paravirtual_ci_gpu() {
  local probe_out="$1" ci_flag="${2:-${GITHUB_ACTIONS:-}}"
  [[ "$ci_flag" == "true" ]] || return 1
  local hv_vmm has_dev is_paravirt metal3_ready
  hv_vmm="$(q4m_probe_field "$probe_out" hv_vmm)"
  has_dev="$(q4m_probe_field "$probe_out" has_device)"
  is_paravirt="$(q4m_probe_field "$probe_out" is_paravirtual)"
  metal3_ready="$(q4m_probe_field "$probe_out" metal3_ready)"
  [[ "$hv_vmm" == "1" ]] || return 1
  [[ "$metal3_ready" == "0" ]] || return 1
  [[ "$has_dev" == "0" || "$is_paravirt" == "1" ]]
}

q4m_check_mac_verify_guards() {
  local ps_snapshot="${1:-}"
  [[ "${Q4M_VERIFY_MAC_ALLOW_BUSY:-0}" != 1 ]] || return 0
  local media_lock="${Q4M_MEDIA_LOCK:-${XDG_CACHE_HOME:-$HOME/.cache}/onmac-media/capture.lock}"
  if [[ -e "$media_lock" ]]; then
    print -u2 -- "[q4-metal] verify-mac: active Media Creation lock detected at $media_lock (override with Q4M_VERIFY_MAC_ALLOW_BUSY=1)"
    return 1
  fi
  local ps_out="$ps_snapshot"
  if [[ -z "$ps_out" ]]; then
    ps_out="$(ps -axww -o pid=,args= 2>/dev/null || true)"
  fi
  local hits
  hits="$(print -r -- "$ps_out" | LC_ALL=C awk -v self="$$" '
    {
      pid = $1
      if (pid == self || pid !~ /^[0-9]+$/) next
      args = $0
      sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", args)
      exe = $2
      sub(/^.*\//, "", exe)
      lexe = tolower(exe)
      if (lexe == "awk" || lexe == "grep" || lexe == "rg") next
      if (lexe ~ /^(openq4-client(_arm64|_x64)?|ioquakezero\.arm64|ioquakelive\.arm64|quakelive\.exe|quake3e(\.arm64|\.x86_64)?|q2pro|ezquake|firststart|q1native|wine|wine64|wineserver|crossover|ffmpeg|screencapture|obs|obs-ffmpeg-mux)$/) {
        print pid " " args
        next
      }
      if (args ~ /\/Quake[^\/]*\.app\/Contents\/MacOS\// || args ~ /\/(OBS|CrossOver)\.app\/Contents\/MacOS\// || args ~ /(^|[[:space:]\/])(onmac-io\/)?media\/(scripts\/|capture)/) {
        print pid " " args
      }
    }
  ')"
  if [[ -n "$hits" ]]; then
    print -u2 -- "[q4-metal] verify-mac: active game or Media Creation process detected; refusing to run while Mac is busy (override with Q4M_VERIFY_MAC_ALLOW_BUSY=1):"
    print -u2 -- "$hits"
    return 1
  fi
  return 0
}

cmd_metal_probe() {
  local probe_out paravirtual_ci=0
  probe_out="$(q4m_probe_metal_device)"
  if q4m_is_paravirtual_ci_gpu "$probe_out"; then
    paravirtual_ci=1
  fi
  print -r -- "$probe_out"
  print -r -- "paravirtual_ci=$paravirtual_ci"
}

cmd_verify_mac() {
  local skip_build=0 with_soak=0 with_launcher=0 dry=0
  while (( $# )); do
    case "$1" in
      --skip-build) skip_build=1; shift ;;
      --with-soak) with_soak=1; shift ;;
      --with-launcher) with_launcher=1; shift ;;
      --dry-run) dry=1; shift ;;
      *) die "verify-mac: unknown option $1 (supported: --skip-build, --with-soak, --with-launcher, --dry-run)" ;;
    esac
  done
  [[ "$UNAME_S" == Darwin && "$UNAME_M" == arm64 ]] \
    || die "verify-mac requires an Apple Silicon Mac (Darwin arm64), not $UNAME_S $UNAME_M"
  [[ "$Q4M_BACKEND" == metal ]] \
    || die "verify-mac requires Q4M_BACKEND=metal (got '$Q4M_BACKEND')"

  local probe_out hv_vmm dev_name is_paravirt metal3_ready
  probe_out="$(q4m_probe_metal_device)"
  hv_vmm="$(q4m_probe_field "$probe_out" hv_vmm)"
  dev_name="$(q4m_probe_field "$probe_out" device)"
  is_paravirt="$(q4m_probe_field "$probe_out" is_paravirtual)"
  metal3_ready="$(q4m_probe_field "$probe_out" metal3_ready)"
  [[ "$hv_vmm" == "0" ]] \
    || die "verify-mac requires bare-metal Apple Silicon hardware (kern.hv_vmm_present=$hv_vmm, device=$dev_name)"
  [[ "$is_paravirt" == "0" && "$metal3_ready" == "1" ]] \
    || die "verify-mac requires real Apple Silicon Metal 3 hardware with MTLGPUFamilyApple7 + MTLGPUFamilyMetal3 + BC textures (device=$dev_name)"

  q4m_check_mac_verify_guards || exit 1
  say "verify-mac: confirmed real Apple Silicon Metal 3 device ($dev_name)"
  if (( dry )); then
    say "verify-mac --dry-run ok (skip_build=$skip_build with_soak=$with_soak with_launcher=$with_launcher)"
    return 0
  fi

  (
    cd "$ROOT"
    export Q4M_WORK Q4M_SRC Q4M_DEPS PYTHONDONTWRITEBYTECODE=1
    if (( ! skip_build )); then
      cmd_fetch
      zsh "$ROOT/scripts/check-q4m-patches.zsh"
      zsh "$ROOT/scripts/check-q4m-shaders.zsh"
      zsh "$ROOT/scripts/test-q4-config.zsh"
      cmd_deps
      cmd_build
      cmd_audit
    fi
    if (( with_launcher )); then
      zsh "$ROOT/app/build.zsh"
      zsh "$ROOT/app/test-updates.zsh"
      zsh "$ROOT/app/test-handover.zsh"
    fi
    cmd_shadercheck
    cmd_fixture
    cmd_smoke
    cmd_shot
    if (( with_soak )); then
      cmd_soak
    fi
    zsh "$ROOT/scripts/q4-proto-harness.zsh" test
    zsh "$ROOT/scripts/test-q4-native-bundle.zsh"
    Q4M_BUNDLE=app zsh "$ROOT/scripts/q4-metal.zsh" bundle
    zsh "$ROOT/scripts/release/quake4-native.zsh" release_check "$Q4M_WORK/dist/$Q4M_BUNDLE_NAME.app"
  )
  say "verify-mac ok ($dev_name: shadercheck + fixture + smoke + shot + bundle + release_check)"
}

cmd_verify() {
  local scope=full base=origin/main dry=0 changed f
  local -aU scopes
  while (( $# )); do
    case "$1" in
      --scope|--base)
        (( $# >= 2 )) || die "verify: missing value for $1"
        if [[ "$1" == --scope ]]; then scope="$2"; else base="$2"; fi
        shift 2 ;;
      --dry-run) dry=1; shift ;;
      *) die "verify: unknown option $1" ;;
    esac
  done
  case "$scope" in
    auto)
      changed="$(git -C "$ROOT" diff --no-renames --name-only --end-of-options "$base...HEAD" --)"
      for f in "${(@f)changed}"; do
        f="${f#games/quake4/}"
        case "$f" in
          q4mtl/*|scripts/check-q4m-shaders.zsh|tools/q4m_bench_4k.py|patches/openq4/000[1-6]-*) scopes+=(renderer) ;;
          patches/openq4/*-metalfx-*) scopes+=(renderer ui) ;;
          patches/openq4/*-proto285-*ui*) scopes+=(net ui) ;;
          patches/openq4/*-proto285-*|scripts/q4-proto-harness.zsh) scopes+=(net) ;;
          patches/openq4/*-retained-*|tools/q4proto/test_retained_*) scopes+=(ui) ;;
          tools/q4proto/*) scopes+=(net) ;;
          app/*|release/*|games/shared/(kit|applauncher)/*|scripts/release/*|scripts/test-q4-native-bundle.zsh|docs/design-assets/q4-*) scopes+=(bundle) ;;
          docs/*) ;;
          *) scopes=(full); break ;;
        esac
      done
      (( $#scopes )) || scopes=(full) ;;
    renderer|ui|net|bundle|full) scopes=("$scope") ;;
    *) die "verify: expected auto, renderer, ui, net, bundle or full" ;;
  esac
  say "verify scopes: $scopes"
  (( dry )) && return 0
  local full=${scopes[(Ie)full]} renderer=${scopes[(Ie)renderer]} ui=${scopes[(Ie)ui]}
  local net=${scopes[(Ie)net]} bundle=${scopes[(Ie)bundle]}
  export Q4M_WORK Q4M_SRC Q4M_DEPS PYTHONDONTWRITEBYTECODE=1
  cmd_fetch
  if (( full || renderer || ui || net )); then
    zsh "$ROOT/scripts/check-q4m-patches.zsh"
  fi
  cmd_deps
  if (( full || renderer || ui || net )) || [[ "$UNAME_S" == Darwin ]]; then
    cmd_build
    cmd_audit
  fi
  if (( full || renderer || ui || net )); then
    cmd_fixture
    cmd_smoke
  fi
  if (( full || renderer )); then
    cmd_shadercheck
    cmd_shot
  fi
  if (( full || net )); then
    zsh "$ROOT/scripts/q4-proto-harness.zsh" test
    zsh "$ROOT/scripts/q4-proto-harness.zsh" client-e2e
  elif (( ui )); then
    python3 -m unittest discover -s "$ROOT/tools/q4proto" -p 'test_retained_*.py' -v
  fi
  if (( full )); then
    if [[ "$UNAME_S" == Linux ]]; then cmd_gen_gltypes --check; fi
    cmd_soak
    cmd_arbscan
  fi
  if (( full || bundle )); then
    zsh "$ROOT/scripts/test-q4-native-bundle.zsh"
    if [[ "$UNAME_S" == Darwin ]]; then
      Q4M_BUNDLE=shared cmd_bundle --fast
    fi
  fi
}

subcmd="${1:-}"
shift || true
case "$subcmd" in
  verify)        cmd_verify "$@" ;;
  verify-mac)    cmd_verify_mac "$@" ;;
  metal-probe)   cmd_metal_probe "$@" ;;
  fetch)         cmd_fetch "$@" ;;
  deps)          cmd_deps "$@" ;;
  gen-gltypes)   cmd_gen_gltypes "$@" ;;
  build)         cmd_build "$@" ;;
  audit)         cmd_audit "$@" ;;
  shadercheck)   cmd_shadercheck "$@" ;;
  fixture)       cmd_fixture "$@" ;;
  smoke)         cmd_smoke "$@" ;;
  soak)          cmd_soak "$@" ;;
  soak-long)     cmd_soak_long "$@" ;;
  focus-check)   cmd_focus_check "$@" ;;
  shot)          cmd_shot "$@" ;;
  ab)            cmd_ab "$@" ;;
  arbscan)       cmd_arbscan "$@" ;;
  source)        cmd_source "$@" ;;
  check)         cmd_check "$@" ;;
  use)           cmd_use "$@" ;;
  prefs)         cmd_prefs "$@" ;;
  collect-logs)
    (( $# <= 1 )) || die "usage: q4-metal.zsh collect-logs [dest_dir]"
    cmd_collect_logs "${1:-}" ;;
  apply-defaults) cmd_apply_defaults "$@" ;;
  import-config) cmd_import_config "$@" ;;
  install-map-pack) cmd_install_map_pack "$@" ;;
  import-maps)   cmd_import_maps "$@" ;;
  bundle)        cmd_bundle "$@" ;;
  bundle-dry)    cmd_bundle_dry "$@" ;;
  play)          cmd_play "$@" ;;
  stop)          cmd_stop "$@" ;;
  status)        cmd_status "$@" ;;
  logs)          cmd_logs "$@" ;;
  *)
    print -r -- "usage: scripts/q4-metal.zsh {verify|verify-mac|metal-probe|fetch|deps|gen-gltypes|build|audit|shadercheck|fixture|smoke|soak|soak-long|focus-check|shot|ab|arbscan|source|check|use|prefs|collect-logs|apply-defaults|import-config|install-map-pack|import-maps|bundle|bundle-dry|play|stop|status|logs}" >&2
    exit 2
    ;;
esac
