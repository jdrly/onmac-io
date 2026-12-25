#!/bin/zsh
set -euo pipefail
setopt extendedglob
zmodload -F zsh/stat b:zstat 2>/dev/null || true
if [[ -n "${QOM_ROOT:-}" ]]; then
  [[ "$QOM_ROOT" == /* ]] || { print -r -- "[q1-metal] QOM_ROOT must be an absolute path: $QOM_ROOT" >&2; exit 1; }
  export QL_WORK="$QOM_ROOT/support" QL_DOWNLOADS="$QOM_ROOT/downloads" QL_LOGS="$QOM_ROOT/logs"
elif [[ "${QOM_SHARED:-0}" == 1 ]]; then
  export QL_WORK="$HOME/Library/Application Support/Quakes on Mac"
  export QL_DOWNLOADS="$HOME/Library/Caches/Quakes on Mac/downloads"
  export QL_LOGS="$HOME/Library/Logs/Quakes on Mac"
fi
if [[ -n "${Q1M_PROBE_DIR:-}" ]]; then
  [[ "$Q1M_PROBE_DIR" == /* ]] || { print -r -- "[q1-metal] Q1M_PROBE_DIR must be an absolute path: $Q1M_PROBE_DIR" >&2; exit 1; }
  mkdir -p "$Q1M_PROBE_DIR"
  QOM_LOGS="$Q1M_PROBE_DIR/logs" Q1M_OFFSCREEN_DIR="$Q1M_PROBE_DIR/offscreen" Q1M_BUILD_LOCK="$Q1M_PROBE_DIR/lock"
fi
[[ -z "${QOM_LOGS:-}" ]] || export QL_LOGS="$QOM_LOGS"
_SCRIPT_DIR="${${(%):-%x}:A:h}"
ROOT="${_SCRIPT_DIR:h}"
SHARED="${ROOT:h}/shared"
if [[ -f "$_SCRIPT_DIR/common.zsh" ]]; then
  source "$_SCRIPT_DIR/common.zsh"
else
  source "$SHARED/scripts/common.zsh"
fi

QOM_NAME="Quakes on Mac"
Q1M_HERE="${0:A:h}"
Q1M_WORK="${Q1M_WORK:-$WORK/q1-metal}"
Q1M_WORK="${Q1M_WORK:A}"
Q1M_RELEASE=0
Q1M_PACK=0
case "${Q1M_BUNDLE:-checkout}" in
  checkout) ;;
  shared) Q1M_APP="${Q1M_APP:-$Q1M_WORK/shared/QuakeNative.app}" ;;
  pack)
    Q1M_BUNDLE=shared
    Q1M_PACK=1
    Q1M_FIRSTSTART=0
    Q1M_FEED_URL=""
    Q1M_ED_PUBLIC_KEY=""
    Q1M_BUNDLE_ID="${Q1M_BUNDLE_ID:-cz.jandrly.quakenative.pack}"
    ;;
  app)
    Q1M_BUNDLE=shared
    Q1M_RELEASE=1
    Q1M_BUNDLE_NAME="${Q1M_BUNDLE_NAME:-Quake Native}"
    Q1M_BUNDLE_ID="${Q1M_BUNDLE_ID:-cz.jandrly.quakenative}"
    Q1M_APP="${Q1M_APP:-$Q1M_WORK/dist/$Q1M_BUNDLE_NAME.app}"
    Q1M_APP_VERSION="${Q1M_APP_VERSION:-0.1.0}"
    [[ "$Q1M_APP_VERSION" == <->.<->.<-> ]] || { print -r -- "[q1-metal] Q1M_APP_VERSION is not a version (0.1.0): '$Q1M_APP_VERSION'" >&2; exit 1; }
    ;;
  *)
    print -r -- "[q1-metal] Q1M_BUNDLE is checkout, shared, pack or app (got '${Q1M_BUNDLE}')" >&2
    exit 1
    ;;
esac

Q1M_APP="${${Q1M_APP:-$Q1M_WORK/QuakeNative.app}:A}"
Q1M_BUNDLE_ID="${Q1M_BUNDLE_ID:-cz.jandrly.quakenative}"
Q1M_BUNDLE_NAME="${Q1M_BUNDLE_NAME:-Quake Native}"
Q1M_SIGN_IDENTITY="${Q1M_SIGN_IDENTITY:--}"
Q1M_ENTITLEMENTS="${Q1M_ENTITLEMENTS:-$SHARED/scripts/entitlements.plist}"

Q1M_SRC="${Q1M_SRC:-$Q1M_WORK/src/ezquake}"
Q1M_CACHE_DIR="${Q1M_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/q1-metal}"
Q1M_CACHE_DIR="${Q1M_CACHE_DIR:A}"
Q1M_BUILD="${Q1M_BUILD:-$Q1M_WORK/build}"
Q1M_BIN="${Q1M_BIN:-$Q1M_WORK/bin}"
Q1M_IW_WORK="${${IW_WORK:-$WORK/iw-metal}:A}"
Q1M_IW_BUILD="$Q1M_IW_WORK/build"
if [[ -n "${QOM_GAME_DIR:-}" ]]; then
  Q1M_PLAYER="$QOM_GAME_DIR"
elif [[ -n "${Q1M_DIR:-}" ]]; then
  Q1M_PLAYER="$Q1M_DIR"
elif [[ -n "${QOM_ROOT:-}" || "${QOM_SHARED:-0}" == 1 ]]; then
  Q1M_PLAYER="$WORK/games/quake-metal"
else
  Q1M_PLAYER="$Q1M_WORK"
fi
Q1M_GAME="${Q1M_GAME:-$Q1M_PLAYER/game}"
Q1M_HOME="${Q1M_HOME:-$Q1M_PLAYER/home}"
Q1M_STATE="$Q1M_PLAYER/state"
Q1M_SOURCE_FILE="$Q1M_PLAYER/source"
Q1M_SOURCE_CONF="$Q1M_PLAYER/source.conf"
Q1M_PREFS_CONF="$Q1M_PLAYER/prefs.conf"
Q1M_CONFIG_CONF="$Q1M_PLAYER/config.conf"
Q1M_PAK1_KEPT="$Q1M_PLAYER/data/pak1.pak"
Q1M_OFFSCREEN_DIR="${Q1M_OFFSCREEN_DIR:-$Q1M_WORK/offscreen}"
Q1M_VCPKG_CACHE="${VCPKG_DEFAULT_BINARY_CACHE:-${Q1M_VCPKG_CACHE:-$Q1M_CACHE_DIR/vcpkg-cache}}"
Q1M_DEPOT_DIR_EXPLICIT=0
if (( ${+Q1M_DEPOT_DIR} )); then
  Q1M_DEPOT_DIR_EXPLICIT=1
else
  Q1M_DEPOT_DIR=""
fi

EZQUAKE_REPO=https://github.com/QW-Group/ezquake-source
EZQUAKE_VERSION=3.6.9
EZQUAKE_COMMIT=b2d448f2c5ac4be4ec40c03dcc9a018c1f837deb
EZQUAKE_QWPROT=dd5165c1b702efeaee391b94f491cd1220018691
EZQUAKE_VCPKG=65e691fcff8fbffe91a3cb7277074bd187b54779

SDL2_VERSION=2.32.10
SDL2_URL=https://github.com/libsdl-org/SDL/releases/download/release-$SDL2_VERSION/SDL2-$SDL2_VERSION.tar.gz
SDL2_SHA256=5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165

NQUAKE_COMMIT=dfb2ac9299f72cbe399bf637dc3f7adc24295edb
NQUAKE_URL="${Q1M_NQUAKE_URL:-${Q1_NQUAKE_URL:-https://raw.githubusercontent.com/nQuake/distfiles/$NQUAKE_COMMIT}}"
NQUAKE_LIST="${Q1M_NQUAKE_LIST:-${Q1_NQUAKE_LIST:-$Q1M_HERE/q1-nquake.list}}"
NQ_DIST="$DOWNLOADS/nquake-files"
PAK0_SHA256=35a9c55e5e5a284a159ad2a62e0e8def23d829561fe2f54eb402dbc0a9a946af
STEAM_QUAKE_APPID=2310
STEAM_QUAKE_DEPOTID=2311
STEAM_QUAKE_DIR="$STEAM_DIR/steamapps/common/Quake"
STEAM_DEPOT_DIRS=(
  "${HOME:-}/Library/Application Support/Steam/"{Steam.AppBundle/Steam/Contents/MacOS/,}"steamapps/content/app_$STEAM_QUAKE_APPID/depot_$STEAM_QUAKE_DEPOTID"
)

QL_SENSITIVITY="${QL_SENSITIVITY:-2}"
QL_M_YAW="${QL_M_YAW:-0.022}"
QL_M_PITCH="${QL_M_PITCH:-0.022}"
QL_FOV="${QL_FOV:-110}"
QL_ZOOMFOV="${QL_ZOOMFOV:-75}"
QL_ZOOMSENSITIVITY="${QL_ZOOMSENSITIVITY:-1}"
Q1M_ZOOM_KEYS="${Q1M_ZOOM_KEYS-MOUSE3}"

if command -v sha256sum >/dev/null 2>&1; then
  SHA256=(sha256sum)
else
  SHA256=(shasum -a 256)
fi

UNAME_S="$(uname -s)"
case "$(uname -m)" in
  arm64|aarch64) Q1M_ARCH=arm64 ;;
  x86_64|amd64)  Q1M_ARCH=x86_64 ;;
  *)             Q1M_ARCH="$(uname -m)" ;;
esac

if [[ "$UNAME_S" == Darwin ]]; then
  Q1M_PLATFORM=darwin
  Q1M_JOBS="${Q1M_JOBS:-${CMAKE_BUILD_PARALLEL_LEVEL:-$(sysctl -n hw.ncpu 2>/dev/null || print 4)}}"
  Q1M_NICE=()
  export MACOSX_DEPLOYMENT_TARGET=15.0
  LAUNCHER_ARCH=(-arch arm64 -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET")
else
  Q1M_PLATFORM=linux
  Q1M_JOBS="${Q1M_JOBS:-${CMAKE_BUILD_PARALLEL_LEVEL:-4}}"
  Q1M_NICE=(nice -n 19)
  LAUNCHER_ARCH=()
fi

Q1M_EXE_NAME=ezquake
Q1M_LOG="$LOGS/q1-metal.log"
NO_BUILD_PATHS=file-prefix-map-1
SDL_KEY="$SDL2_SHA256-$Q1M_PLATFORM-$Q1M_ARCH-$NO_BUILD_PATHS${MACOSX_DEPLOYMENT_TARGET:+-$MACOSX_DEPLOYMENT_TARGET}"
Q1M_SDL="${Q1M_SDL:-$Q1M_CACHE_DIR/deps/sdl2-$SDL_KEY}"

RO_EZQUAKE_PATCHES=(
  "$ROOT/patches/ezquake/0003-vcpkg-without-speex.patch"
  "$ROOT/patches/ezquake/0004-osx-raw-mouse.patch"
  "$ROOT/patches/ezquake/0005-zoom-cvars.patch"
)

say() { print -r -- "[q1-metal] $*"; }
die() { print -r -- "[q1-metal] $*" >&2; exit 1; }

no_game() {
  [[ -z "${Q1M_PROBE_DIR:-}" ]] || return 0
  local g
  if [[ "$UNAME_S" == Darwin ]] && pgrep -xi 'ioquakezero[.]arm64|ioquakelive[.]arm64|quakelive[.]exe|q2pro|ezquake|ironwail|openq4|wine|wine64|wineserver' >/dev/null; then
    die "a game or Wine is running"
  fi
  g=$(ps -axww -o command= 2>/dev/null | grep -i -E '^[a-z]:\\.*\\(quakelive_steam|quake4|quake2)\.exe( |$)' | head -1 || true)
  [[ -n "$g" ]] || g=$(ps -axww -o comm= 2>/dev/null | grep -E '/(q2pro|ezquake[^/]*|ironwail|ioquakelive[^/]*)$' | head -1 || true)
  [[ -z "$g" ]] || die "a game runs (${g[1,80]}): this waits until it has ended"
}

zmodload zsh/system
BUILD_LOCK="${Q1M_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}"
LOCK_HELD=0
LOCK_PID=0
acquire_lock() {
  [[ "$UNAME_S" == Darwin || -n "${Q1M_BUILD_LOCK:-}" ]] || return 0
  mkdir "$BUILD_LOCK" 2>/dev/null || die "another build holds $BUILD_LOCK: wait until it finishes"
  LOCK_HELD=1
  LOCK_PID=$sysparams[pid]
}
release_lock() {
  (( LOCK_HELD && sysparams[pid] == LOCK_PID )) || return 0
  rmdir "$BUILD_LOCK" 2>/dev/null || true
  LOCK_HELD=0
  LOCK_PID=0
}
OWNER=$sysparams[pid]
CACHE_LOCK=""
STAGE_DIR=""
CACHE_STAGE=""
cleanup() {
  (( sysparams[pid] == OWNER )) || return 0
  [[ -z "$STAGE_DIR" ]] || rm -rf -- "$STAGE_DIR"
  [[ -z "$CACHE_STAGE" ]] || rm -rf -- "$CACHE_STAGE"
  [[ -z "$CACHE_LOCK" ]] || rmdir "$CACHE_LOCK" 2>/dev/null || true
  CACHE_STAGE=""
  STAGE_DIR=""
  CACHE_LOCK=""
}
trap 'cleanup; release_lock' EXIT ZERR
TRAPINT() { cleanup; release_lock; exit 130; }
TRAPTERM() { cleanup; release_lock; exit 143; }

stage_cache() {
  local lock="$Q1M_CACHE_DIR/$1.lock" start=$SECONDS
  mkdir -p "$Q1M_CACHE_DIR" "$2"
  until mkdir "$lock" 2>/dev/null; do
    (( SECONDS - start < 900 )) || die "timeout waiting for $lock"
    sleep 1
  done
  CACHE_LOCK="$lock"
  CACHE_STAGE=$(mktemp -d "$Q1M_CACHE_DIR/.q1m.XXXXXXXX")
  STAGE_DIR=$(mktemp -d "$2/.q1m.XXXXXXXX")
}

checkout_pin() {
  local name="$1" url="$2" pin="$3" dst="$4"
  local mirror="$Q1M_CACHE_DIR/$name.git"
  local -a depth=() reference=(--reference-if-able "$mirror")
  if [[ "$name" == vcpkg ]]; then
    mirror="$Q1M_CACHE_DIR/$name-$pin.git"
    depth=(--depth=1)
    reference=()
  fi
  if [[ ! -e "$dst/.git" ]]; then
    [[ ! -e "$dst" || ( -d "$dst" && -z "$(ls -A "$dst")" ) ]] || die "refusing to overwrite $dst"
    if [[ ! -d "$mirror" ]]; then
      git init -q --bare "$CACHE_STAGE/repo"
      git -C "$CACHE_STAGE/repo" fetch -q "${depth[@]}" --no-tags "$url" "${pin}:refs/heads/pin"
      git -C "$CACHE_STAGE/repo" symbolic-ref HEAD refs/heads/pin
      mv "$CACHE_STAGE/repo" "$mirror"
    fi
    git clone -q --no-hardlinks --no-checkout "${reference[@]}" "$mirror" "$STAGE_DIR/checkout"
    git -C "$STAGE_DIR/checkout" remote set-url origin "$url"
    [[ ! -d "$dst" ]] || rmdir "$dst"
    mv "$STAGE_DIR/checkout" "$dst"
  fi
  git -C "$dst" cat-file -e "$pin^{commit}" 2>/dev/null || git -C "$dst" fetch -q --depth=1 origin "$pin"
  git -C "$dst" update-ref --no-deref HEAD "$pin"
}

overlay_hash() {
  (cd "$ROOT/q1mtl" && find . -type f ! -name '.q1m-overlay-stamp' | LC_ALL=C sort | xargs cat) | {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi
  } | cut -d' ' -f1
}

patches_hash() {
  local -a plist=($RO_EZQUAKE_PATCHES "$ROOT"/patches/ezquake-metal/*.patch(N))
  (( $#plist >= 4 )) || die "missing patches in patches/ezquake-metal/"
  cat "${plist[@]}" | {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi
  } | cut -d' ' -f1
}

sync_overlay() {
  local dst="$Q1M_SRC/src/q1mtl" h
  mkdir -p "$dst"
  rsync -ac --delete --exclude '.q1m-overlay-stamp' "$ROOT/q1mtl/" "$dst/" || die "rsync q1mtl/ into $dst failed"
  h=$(overlay_hash)
  {
    print -r -- "source=$ROOT/q1mtl"
    print -r -- "sha256=$h"
    print -r -- "commit=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown)"
    print -r -- "synced=$(date '+%F %T')"
  } >"$dst/.q1m-overlay-stamp"
}

fetch_ezquake() {
  local p ph oh
  local -a metal_patches=("$ROOT"/patches/ezquake-metal/*.patch(N))
  no_game
  say "1/4 fetching ezQuake $EZQUAKE_VERSION at ${EZQUAKE_COMMIT[1,8]}, applying patches, and syncing q1mtl overlay"
  for p in $RO_EZQUAKE_PATCHES; do
    [[ -f "$p" ]] || die "required read-only patch missing: $p"
  done
  (( $#metal_patches > 0 )) || die "no patches found in $ROOT/patches/ezquake-metal"

  stage_cache sources "${Q1M_SRC:h}"
  checkout_pin ezquake "$EZQUAKE_REPO" "$EZQUAKE_COMMIT" "$Q1M_SRC"
  [[ "$(git -C "$Q1M_SRC" rev-parse "HEAD:src/qwprot")" == "$EZQUAKE_QWPROT" && "$(git -C "$Q1M_SRC" rev-parse "HEAD:vcpkg")" == "$EZQUAKE_VCPKG" ]] ||
    die "ezQuake submodules do not match pinned commits"
  local tree
  tree=$(
    export GIT_INDEX_FILE="$STAGE_DIR/index"
    git -C "$Q1M_SRC" read-tree HEAD
    for p in $RO_EZQUAKE_PATCHES $metal_patches; do
      git -C "$Q1M_SRC" apply --cached "$p" || die "${p:t} does not apply cleanly to ezQuake $EZQUAKE_VERSION"
    done
    git -C "$Q1M_SRC" write-tree
  )
  git -C "$Q1M_SRC" read-tree --reset -u "$tree"
  git -C "$Q1M_SRC" clean --quiet -fd -e src/qwprot -e vcpkg -e src/q1mtl
  checkout_pin qwprot https://github.com/QW-Group/qwprot.git "$EZQUAKE_QWPROT" "$Q1M_SRC/src/qwprot"
  checkout_pin vcpkg https://github.com/Microsoft/vcpkg "$EZQUAKE_VCPKG" "$Q1M_SRC/vcpkg"
  git -C "$Q1M_SRC/src/qwprot" read-tree --reset -u HEAD
  git -C "$Q1M_SRC/vcpkg" read-tree --reset -u HEAD
  cleanup

  sync_overlay
  ph=$(patches_hash)
  oh=$(overlay_hash)
  print -r -- "$EZQUAKE_COMMIT $ph $oh" >"$Q1M_SRC/.q1m-stamp"
}

build_sdl2() {
  local tarball="$Q1M_CACHE_DIR/downloads/SDL2-$SDL2_VERSION.tar.gz"
  stage_cache sdl2 "${Q1M_SDL:h}"
  local src="$STAGE_DIR/SDL2-$SDL2_VERSION"
  local stamp="$Q1M_SDL/.q1m-sdl2-stamp"
  local expected="$SDL_KEY"

  if [[ -f "$Q1M_SDL/lib/libSDL2.a" && "$(cat "$stamp" 2>/dev/null)" == "$expected" ]]; then
    say "2/4 SDL2 $SDL2_VERSION (static, -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON): built"
    return 0
  fi
  no_game
  say "2/4 SDL2 $SDL2_VERSION (static, -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON)"
  mkdir -p "${tarball:h}" "$LOGS"
  if [[ "$(sha256_of "$tarball")" != "$SDL2_SHA256" ]]; then
    ${Q1M_NICE[@]} curl -fL --retry 3 -o "$CACHE_STAGE/download" "$SDL2_URL" || die "SDL2 $SDL2_VERSION download failed"
    mv -f "$CACHE_STAGE/download" "$tarball"
  fi
  [[ "$(sha256_of "$tarball")" == "$SDL2_SHA256" ]] || die "$tarball sha256 mismatch ($(sha256_of "$tarball"))"

  tar -xzf "$tarball" -C "$STAGE_DIR"
  local map="-ffile-prefix-map=$src/="
  local -a extra=()
  if [[ "$UNAME_S" == Darwin ]]; then
    extra+=(-DCMAKE_OBJC_FLAGS="$map" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET")
  else
    extra+=(-DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF)
  fi
  {
    ${Q1M_NICE[@]} cmake -S "$src" -B "$src/build" -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX="$Q1M_SDL" \
      -DCMAKE_C_FLAGS="$map" \
      -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST=OFF \
      -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON \
      "${extra[@]}" &&
    ${Q1M_NICE[@]} cmake --build "$src/build" -j "$Q1M_JOBS" &&
    ${Q1M_NICE[@]} cmake --install "$src/build" --prefix "$STAGE_DIR/install"
  } >"$LOGS/q1-metal-build-sdl2.log" 2>&1 || { tail -30 "$LOGS/q1-metal-build-sdl2.log" >&2; die "SDL2 does not build: $LOGS/q1-metal-build-sdl2.log"; }
  [[ -f "$STAGE_DIR/install/lib/libSDL2.a" ]] || die "SDL2 installed no libSDL2.a: $LOGS/q1-metal-build-sdl2.log"
  cp "$src/LICENSE.txt" "$STAGE_DIR/install/"
  print -r -- "$expected" >"$STAGE_DIR/install/${stamp:t}"
  [[ ! -e "$Q1M_SDL" ]] || mv "$Q1M_SDL" "$STAGE_DIR/old"
  mv "$STAGE_DIR/install" "$Q1M_SDL"
}

vcpkg_errors() {
  sed '/^Please ensure you.re using the latest port files/,$d' "$1" | tail -40
  sed -n -e '/^<details><summary>vcpkg[.]json/q' -e '/^<details>/,$p' "$1" | tail -80
}

built_binary_path() {
  if [[ "$UNAME_S" == Darwin ]]; then
    if [[ -x "$Q1M_BUILD/ezquake.app/Contents/MacOS/ezquake" ]]; then
      print -r -- "$Q1M_BUILD/ezquake.app/Contents/MacOS/ezquake"
    elif [[ -x "$Q1M_BUILD/ezQuake.app/Contents/MacOS/ezQuake" ]]; then
      print -r -- "$Q1M_BUILD/ezQuake.app/Contents/MacOS/ezQuake"
    fi
  else
    local cand="$Q1M_BUILD/ezquake-linux-$(uname -m)"
    [[ -x "$cand" ]] && print -r -- "$cand"
  fi
}

build_ezquake() {
  local expected_stamp="$EZQUAKE_COMMIT $(patches_hash) $(overlay_hash)"
  [[ "$(cat "$Q1M_SRC/.q1m-stamp" 2>/dev/null)" == "$expected_stamp" ]] || die "source tree stamp mismatch; run scripts/q1-metal.zsh fetch first"
  no_game
  say "3/4 ezQuake $EZQUAKE_VERSION (RENDERER_METAL=ON, zero OpenGL)"
  mkdir -p "$Q1M_BUILD" "$LOGS"
  local launcher=""
  if [[ "${Q1M_CCACHE:-1}" != 0 ]] && whence -p ccache >/dev/null; then
    export CCACHE_DIR="$Q1M_CACHE_DIR/ccache" CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-10G}"
    export CCACHE_BASEDIR="${Q1M_WORK:A}" CCACHE_NOHASHDIR=true
    launcher=ccache
  fi

  local map="-ffile-prefix-map=$Q1M_SRC/= -ffile-prefix-map=$ROOT/="
  if [[ "$UNAME_S" == Darwin ]]; then
    [[ "$Q1M_SRC" != *[[:space:]]* ]] || die "source path contains whitespace, which vcpkg flags cannot carry: $Q1M_SRC"
    local triplet="$Q1M_SRC/cmake/triplets/arm64-osx.cmake" key
    key=$({ print -r -- "$EZQUAKE_VCPKG $NO_BUILD_PATHS $MACOSX_DEPLOYMENT_TARGET"; cat "$triplet" "$Q1M_SRC/vcpkg.json"; xcrun clang --version; } | "${SHA256[@]}" | cut -d' ' -f1)
    local deps="$Q1M_CACHE_DIR/deps/vcpkg-$key"
    stage_cache vcpkg "${deps:h}"
    if [[ ! -d "$deps" ]]; then
      mkdir -p "$Q1M_VCPKG_CACHE" "$STAGE_DIR/triplets" "$STAGE_DIR/ports"
      {
        cat "$triplet"
        print
        print -r -- "set(VCPKG_OSX_DEPLOYMENT_TARGET $MACOSX_DEPLOYMENT_TARGET)"
        print -r -- "set(VCPKG_C_FLAGS \"-ffile-prefix-map=$Q1M_SRC/vcpkg/buildtrees/=\")"
        print -r -- "set(VCPKG_CXX_FLAGS \"-ffile-prefix-map=$Q1M_SRC/vcpkg/buildtrees/=\")"
      } >"$STAGE_DIR/triplets/arm64-osx.cmake"
      if [[ -f "$Q1M_SRC/vcpkg/ports/libogg/portfile.cmake" ]] &&
         grep -q 'gitlab.xiph.org' "$Q1M_SRC/vcpkg/ports/libogg/portfile.cmake" &&
         grep -q 'REF v1.3.5' "$Q1M_SRC/vcpkg/ports/libogg/portfile.cmake"; then
        cp -R "$Q1M_SRC/vcpkg/ports/libogg" "$STAGE_DIR/ports/libogg"
        python3 - "$STAGE_DIR/ports/libogg/portfile.cmake" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s2, n = re.subn(
    r"vcpkg_from_gitlab\([^)]*gitlab\.xiph\.org[^)]*\)",
    """vcpkg_from_github(
    OUT_SOURCE_PATH SOURCE_PATH
    REPO xiph/ogg
    REF v1.3.5
    SHA512 ecc1be8d09ebe9947128c3c8e858adb6881664b03a3a6ca9c6effae6515a0e7458ca3861ccfd5edad0c84963375dec0c7793cc15a4a25d7ec8d19734c8e60056
    HEAD_REF master
)""",
    s,
    count=1,
    flags=re.S,
)
assert n == 1, "failed to rewrite libogg portfile overlay"
open(p, "w").write(s2)
PY
      fi
      (
        cd "$Q1M_SRC"
        ./vcpkg/bootstrap-vcpkg.sh -disableMetrics &&
        env -u VCPKG_ROOT VCPKG_DEFAULT_BINARY_CACHE="$Q1M_VCPKG_CACHE" VCPKG_DISABLE_METRICS=1 \
          VCPKG_DOWNLOADS="$Q1M_CACHE_DIR/downloads" CMAKE_POLICY_VERSION_MINIMUM=3.5 \
          ./vcpkg/vcpkg install --triplet=arm64-osx --overlay-triplets="$STAGE_DIR/triplets" \
            --overlay-ports="$STAGE_DIR/ports" \
            --x-install-root="$STAGE_DIR/install" --clean-after-build
      ) >"$LOGS/q1-metal-build-vcpkg.log" 2>&1 ||
        { vcpkg_errors "$LOGS/q1-metal-build-vcpkg.log" >&2; die "vcpkg install failed: $LOGS/q1-metal-build-vcpkg.log"; }
      mv "$STAGE_DIR/install" "$deps"
    fi
    cleanup
    ln -sfn "$deps" "$Q1M_BUILD/q1m-vcpkg"
    {
      env -u VCPKG_ROOT VCPKG_DEFAULT_BINARY_CACHE="$Q1M_VCPKG_CACHE" VCPKG_DISABLE_METRICS=1 CMAKE_POLICY_VERSION_MINIMUM=3.5 \
        cmake -S "$Q1M_SRC" -B "$Q1M_BUILD" -G Ninja \
          -DCMAKE_BUILD_TYPE=Release \
          -DCMAKE_C_COMPILER_LAUNCHER="$launcher" -DCMAKE_OBJC_COMPILER_LAUNCHER="$launcher" \
          -DGIT_SUBMODULE=OFF \
          -DRENDERER_METAL=ON \
          -DENABLE_LTO=OFF \
          -DCMAKE_C_FLAGS="$map" \
          -DCMAKE_OBJC_FLAGS="$map" \
          -DCMAKE_TOOLCHAIN_FILE="$Q1M_SRC/vcpkg/scripts/buildsystems/vcpkg.cmake" \
          -DVCPKG_MANIFEST_INSTALL=OFF -DVCPKG_INSTALLED_DIR="$deps" \
          -DVCPKG_TARGET_TRIPLET=arm64-osx \
          -DVCPKG_LIBRARY_LINKAGE=static \
          -DVCPKG_CRT_LINKAGE=dynamic \
          -DVCPKG_APPLOCAL_DEPS=OFF \
          -DUSE_SYSTEM_LIBS=OFF \
          -DCMAKE_OSX_ARCHITECTURES=arm64 \
          -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
          -DSDL2_DIR="$Q1M_SDL/lib/cmake/SDL2" &&
      cmake --build "$Q1M_BUILD" -j "$Q1M_JOBS"
    } >"$LOGS/q1-metal-build-ezquake.log" 2>&1 || { tail -40 "$LOGS/q1-metal-build-ezquake.log" >&2; die "ezQuake (metal) does not build: $LOGS/q1-metal-build-ezquake.log"; }
  else
    {
      env PKG_CONFIG_PATH="$Q1M_SDL/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" \
        ${Q1M_NICE[@]} cmake -S "$Q1M_SRC" -B "$Q1M_BUILD" -G Ninja \
          -DCMAKE_BUILD_TYPE=Release \
          -DCMAKE_C_COMPILER_LAUNCHER="$launcher" -DCMAKE_OBJC_COMPILER_LAUNCHER="$launcher" \
          -DGIT_SUBMODULE=OFF \
          -DRENDERER_METAL=ON \
          -DENABLE_LTO=OFF \
          -DUSE_SYSTEM_LIBS=ON \
          -DCMAKE_C_FLAGS="$map" &&
      ${Q1M_NICE[@]} cmake --build "$Q1M_BUILD" -j "$Q1M_JOBS"
    } >"$LOGS/q1-metal-build-ezquake.log" 2>&1 || { tail -40 "$LOGS/q1-metal-build-ezquake.log" >&2; die "ezQuake (metal) does not build: $LOGS/q1-metal-build-ezquake.log"; }
  fi
}

audit_build() {
  local bin="$1" bad dep_count cmd_count
  say "4/4 auditing linkage, symbols, ninja deps, and compiled units"

  local deps_out cmds_out
  deps_out=$(ninja -C "$Q1M_BUILD" -t deps)
  dep_count=$(print -r -- "$deps_out" | grep -c '^    ' || true)
  (( dep_count > 0 )) || die "ninja -t deps reported zero header dependencies"
  bad=$(print -r -- "$deps_out" | grep -E 'OpenGL\.framework|/GL/|SDL_opengl|vulkan|MoltenVK|glmt' || true)
  [[ -z "$bad" ]] || die "ninja -t deps references forbidden OpenGL/Vulkan/MoltenVK/glmt headers:
$bad"
  [[ "$deps_out" == *"$Q1M_SDL/include/SDL2/SDL.h"* ]] || die "ninja -t deps did not use pinned SDL2 headers from $Q1M_SDL"

  cmds_out=$(ninja -C "$Q1M_BUILD" -t commands)
  cmd_count=$(print -r -- "$cmds_out" | grep -cE '\.(c|m)([[:space:]]|$)' || true)
  (( cmd_count > 0 )) || die "ninja -t commands reported zero C/ObjC compile commands"
  bad=$(print -r -- "$cmds_out" | grep -E '(^|[[:space:]/])((gl|glc|glm)_[^/[:space:]]+|vid_common_gl)\.c([[:space:]]|$)' || true)
  [[ -z "$bad" ]] || die "ninja -t commands compiled forbidden GL source files:
$bad"

  local sdl_cfg="$Q1M_SDL/include/SDL2/SDL_config.h"
  [[ -f "$sdl_cfg" ]] || die "missing $sdl_cfg"
  if grep -qE '^#define SDL_VIDEO_(OPENGL|VULKAN)' "$sdl_cfg"; then
    die "SDL2 was built with OpenGL or Vulkan enabled in $sdl_cfg"
  fi
  if [[ "$UNAME_S" == Darwin ]]; then
    grep -q '^#define SDL_VIDEO_METAL 1$' "$sdl_cfg" || die "SDL2 was built without SDL_VIDEO_METAL on Darwin"
  fi

  local -a objs=("$Q1M_BUILD"/CMakeFiles/ezquake.dir/src/**/*.o(N))
  (( $#objs > 0 )) || die "no ezQuake/q1mtl object files found in $Q1M_BUILD"
  bad=$(nm "${objs[@]}" | grep -E '(^| )_?(gl[A-Z]|GL_[A-Z]|GLM_|GLC_|SDL_GL_|SDL_Vulkan_|CGL|NSOpenGL|vk[A-Z]|VK_|glmt)|newLibraryWithSource' | grep -vE '(^| )_?glConfig$' || true)
  [[ -z "$bad" ]] || die "ezQuake/q1mtl object files contain forbidden symbols:
$bad"

  if [[ "$UNAME_S" == Darwin ]]; then
    local otool_out
    otool_out=$(otool -L "$bin")
    [[ "$otool_out" == *"Metal.framework"* ]] || die "${bin:t} does not link Metal.framework"
    [[ "$otool_out" == *"QuartzCore.framework"* ]] || die "${bin:t} does not link QuartzCore.framework"
    bad=$(print -r -- "$otool_out" | grep -E 'OpenGL(ES)?\.framework|/libGL[^a-z]|/libEGL|/libGLES|MoltenVK|libvulkan|libglmt' || true)
    [[ -z "$bad" ]] || die "${bin:t} links forbidden OpenGL/Vulkan/MoltenVK/glmt libraries:
$bad"

    bad=$(nm -u "$bin" | grep -E '(^| )_(gl[A-Z]|GL_[A-Z]|GLM_|GLC_|SDL_GL_|SDL_Vulkan_|CGL|NSOpenGL|vk[A-Z]|VK_|glmt)|newLibraryWithSource' || true)
    [[ -z "$bad" ]] || die "${bin:t} has forbidden undefined symbols in nm -u:
$bad"

    bad=$(nm -m "$bin" | grep -E '(^| )_(gl[A-Z]|GL_[A-Z]|GLM_|GLC_|CGL|NSOpenGL|vk[A-Z]|VK_|glmt)|newLibraryWithSource' | grep -vE ' _glConfig($| )' || true)
    [[ -z "$bad" ]] || die "${bin:t} has forbidden symbols in nm -m:
$bad"

    local mlib="$Q1M_BUILD/q1mtl.metallib"
    local scheck="$Q1M_BUILD/q1mtlshadercheck"
    [[ -f "$mlib" ]] || die "prebuilt metallib missing: $mlib"
    [[ -x "$scheck" ]] || die "q1mtlshadercheck missing: $scheck"
    bad=$(nm -m "$scheck" | grep -E 'newLibraryWithSource' || true)
    [[ -z "$bad" ]] || die "q1mtlshadercheck references forbidden newLibraryWithSource:
$bad"
    "$scheck" "$mlib" || die "q1mtlshadercheck failed on $mlib"
  else
    local ldd_out
    ldd_out=$(ldd "$bin")
    bad=$(print -r -- "$ldd_out" | grep -E 'libGL\.|libOpenGL\.|libGLX\.|libEGL\.|libGLES|libvulkan|libglmt' || true)
    [[ -z "$bad" ]] || die "${bin:t} links forbidden OpenGL/Vulkan/glmt libraries:
$bad"

    bad=$(nm -u "$bin" | grep -E '(^| )_?(gl[A-Z]|GL_[A-Z]|GLM_|GLC_|SDL_GL_|SDL_Vulkan_|CGL|NSOpenGL|vk[A-Z]|VK_|glmt)|newLibraryWithSource' || true)
    [[ -z "$bad" ]] || die "${bin:t} has forbidden undefined symbols in nm -u:
$bad"

    bad=$(nm "$bin" | grep -E '(^| )_?(gl[A-Z]|GL_[A-Z]|GLM_|GLC_|CGL|NSOpenGL|vk[A-Z]|VK_|glmt)|newLibraryWithSource' | grep -vE '(^| )_?glConfig$' || true)
    [[ -z "$bad" ]] || die "${bin:t} has forbidden symbols in nm:
$bad"
  fi

  [[ -x "$Q1M_BUILD/mkq1fixture" ]] || die "mkq1fixture missing: $Q1M_BUILD/mkq1fixture"
  [[ -x "$Q1M_BUILD/pngcheck" ]] || die "pngcheck missing: $Q1M_BUILD/pngcheck"

  mkdir -p "$Q1M_BIN"
  cp -f "$bin" "$Q1M_BIN/$Q1M_EXE_NAME"
  cp -f "$Q1M_BUILD/mkq1fixture" "$Q1M_BIN/mkq1fixture"
  cp -f "$Q1M_BUILD/pngcheck" "$Q1M_BIN/pngcheck"
  if [[ "$UNAME_S" == Darwin ]]; then
    cp -f "$Q1M_BUILD/q1mtl.metallib" "$Q1M_BIN/q1mtl.metallib"
    cp -f "$Q1M_BUILD/q1mtlshadercheck" "$Q1M_BIN/q1mtlshadercheck"
  fi
  print -r -- "ezquake $EZQUAKE_VERSION (${EZQUAKE_COMMIT[1,8]}), SDL2 $SDL2_VERSION, q1mtl $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown), built $(date '+%F %T') ($Q1M_PLATFORM-$Q1M_ARCH)" >"$Q1M_BIN/VERSION"
  say "audits passed ($dep_count dep entries, $cmd_count compile commands): $(cat "$Q1M_BIN/VERSION")"
}

build_ironwail() {
  local log="$LOGS/q1-metal-build-ironwail.log"
  local -a iw=(env IW_WORK="$Q1M_IW_WORK" IW_CACHE="$Q1M_CACHE_DIR" ${Q1M_NICE[@]} zsh "$ROOT/scripts/iw-metal.zsh")
  say "building and auditing Ironwail with iwmtl"
  { $iw build && $iw audit; } >"$log" 2>&1 || { tail -40 "$log" >&2; die "Ironwail does not build: $log"; }
  say "Ironwail passed: $(<"$Q1M_IW_BUILD/VERSION")"
}

cmd_build() {
  local tool
  local -a tools=(git cmake ninja curl tar rsync python3)
  if [[ "$UNAME_S" == Darwin ]]; then
    tools+=(otool nm xcrun)
  else
    tools+=(ldd nm pkg-config)
  fi
  for tool in $tools; do
    whence -p $tool >/dev/null || die "$tool is not on PATH"
  done
  acquire_lock
  mkdir -p "$Q1M_WORK" "$LOGS"
  fetch_ezquake
  build_sdl2
  cleanup
  build_ezquake
  local bin
  bin=$(built_binary_path)
  [[ -n "$bin" && -x "$bin" ]] || die "built ezQuake binary not found in $Q1M_BUILD"
  audit_build "$bin"
  [[ "${Q1M_IRONWAIL:-1}" == 0 ]] || build_ironwail
}

cmd_status() {
  local ver="not built"
  [[ -f "$Q1M_BIN/VERSION" ]] && ver=$(cat "$Q1M_BIN/VERSION")
  print -r -- "work=$Q1M_WORK"
  print -r -- "src=$Q1M_SRC"
  print -r -- "sdl2=$([[ -f "$Q1M_SDL/lib/libSDL2.a" ]] && print built || print missing)"
  print -r -- "binary=$([[ -x "$Q1M_BIN/$Q1M_EXE_NAME" ]] && print "$Q1M_BIN/$Q1M_EXE_NAME" || print missing)"
  print -r -- "app=$([[ -x "$Q1M_APP/Contents/MacOS/$Q1M_EXE_NAME" ]] && print "$Q1M_APP" || print missing)"
  print -r -- "game=$([[ -f "$Q1M_GAME/id1/pak0.pak" ]] && print "$Q1M_GAME" || print missing)"
  print -r -- "running=$([[ -n "$(q1m_pids)$(iw_pids)" ]] && print 1 || print 0)"
  print -r -- "version=$ver"
}

pids_of() {
  ps -axww -o pid=,command= 2>/dev/null | awk -v a="$1" -v b="$2" '
    { pid = $1; $1 = ""; sub(/^ +/, ""); if (index($0, a) == 1 || index($0, b) == 1) print pid }
  ' || true
}
q1m_pids() { pids_of "$Q1M_APP/Contents/MacOS/$Q1M_EXE_NAME" "$Q1M_BIN/$Q1M_EXE_NAME"; }
iw_pids() { pids_of "$Q1M_APP/Contents/MacOS/ironwail" "$Q1M_IW_BUILD/ironwail"; }
q1m_running() { [[ -n "$(q1m_pids)" ]]; }

cmd_stop() {
  local -a pids=($(q1m_pids) $(iw_pids))
  if (( $#pids )); then
    kill $pids 2>/dev/null || true
    say "Quake (metal) is asked to end"
  else
    say "Quake (metal) does not run"
  fi
}

copy_file() {
  if [[ "$UNAME_S" == Darwin ]]; then
    cp -c "$1" "$2" 2>/dev/null || cp "$1" "$2"
  else
    cp --reflink=auto "$1" "$2"
  fi
}

copy_tree_ro() {
  local src="$1" dst="$2"
  mkdir -p "$dst"
  if [[ "$UNAME_S" == Darwin ]]; then
    cp -cR "$src/." "$dst/" 2>/dev/null || cp -R "$src/." "$dst/"
  else
    cp -a --reflink=auto "$src/." "$dst/"
  fi
}

seed_game_from_q1() {
  [[ ! -f "$Q1M_GAME/id1/pak0.pak" ]] || return 0
  local -a cands=()
  [[ -z "${Q1M_SEED_DIR:-}" ]] || cands+=("$Q1M_SEED_DIR")
  cands+=("$WORK/q1/nquake")
  local cand src=""
  for cand in "${cands[@]}"; do
    [[ -f "$cand/id1/pak0.pak" ]] || continue
    [[ "${cand:A}" != "${Q1M_GAME:A}" ]] || continue
    src="$cand"
    break
  done
  [[ -n "$src" ]] || return 1
  local tmp="${Q1M_GAME:h}/.${Q1M_GAME:t}.seed.new"
  mkdir -p "${Q1M_GAME:h}"
  rm -rf "$tmp"
  copy_tree_ro "$src" "$tmp" || { rm -rf "$tmp"; die "could not seed $Q1M_GAME from $src"; }
  if [[ -d "$Q1M_GAME" ]]; then
    rmdir "$Q1M_GAME" 2>/dev/null || { rm -rf "$tmp"; die "$Q1M_GAME exists without id1/pak0.pak and is not empty"; }
  fi
  write_pro_defaults "$tmp"
  mv "$tmp" "$Q1M_GAME"
  say "seeded $Q1M_GAME read-only from $src"
  return 0
}

file_size() {
  if [[ ! -f "$1" ]]; then
    print 0
    return 0
  fi
  if (( $+builtins[zstat] )); then
    zstat +size -- "$1" 2>/dev/null || print 0
    return 0
  fi
  wc -c <"$1" | tr -d ' '
}

file_mtime() {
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

kv_get() { [[ -f "$1" ]] && sed -n "s/^$2=//p" "$1" | tail -1 || true; }
kv_set() {
  local file=$1 key=$2 val=$3
  mkdir -p "${file:h}"
  { [[ ! -f "$file" ]] || grep -v "^$key=" "$file" || true; [[ -z "$val" ]] || print -r -- "$key=$val"; } >"$file.new"
  mv -f "$file.new" "$file"
}
conf_get() { kv_get "$Q1M_SOURCE_CONF" "$1"; }
conf_set() { kv_set "$Q1M_SOURCE_CONF" "$1" "$2"; }

pak_valid() {
  local f=$1 fsize bytes
  local -a b
  local -i dir_off dir_sz
  [[ -f "$f" && -r "$f" ]] || return 1
  fsize=$(file_size "$f")
  (( fsize >= 12 )) || return 1
  [[ "$(LC_ALL=C head -c 4 "$f" 2>/dev/null)" == "PACK" ]] || return 1
  bytes=$(LC_ALL=C od -An -t u1 -j 4 -N 8 "$f" 2>/dev/null) || return 1
  b=(${=bytes})
  (( $#b == 8 )) || return 1
  dir_off=$(( b[1] + b[2]*256 + b[3]*65536 + b[4]*16777216 ))
  dir_sz=$(( b[5] + b[6]*256 + b[7]*65536 + b[8]*16777216 ))
  (( dir_off >= 12 && dir_sz > 0 && dir_sz % 64 == 0 && dir_off + dir_sz <= fsize ))
}

pak_has() {
  local f=$1 entry=$2 bytes
  local -a b
  local -i dir_off dir_sz
  pak_valid "$f" || return 1
  bytes=$(LC_ALL=C od -An -t u1 -j 4 -N 8 "$f" 2>/dev/null) || return 1
  b=(${=bytes})
  dir_off=$(( b[1] + b[2]*256 + b[3]*65536 + b[4]*16777216 ))
  dir_sz=$(( b[5] + b[6]*256 + b[7]*65536 + b[8]*16777216 ))
  (( dir_sz < 1048576 )) || return 1
  [[ -n "$(LC_ALL=C tail -c +$((dir_off + 1)) "$f" | LC_ALL=C head -c "$dir_sz" | LC_ALL=C tr -c '[:print:]' '\n' | grep -x -F "$entry" || true)" ]]
}

find_pak1() {
  setopt local_options extended_glob
  if [[ -f "$1" && "${(L)1:t}" == pak1.pak ]]; then
    print -r -- "$1"
    return 0
  fi
  [[ -d "$1" ]] || return 0
  local found=("$1"/(#i)id1/(#i)pak1.pak(N.) "$1"/(#i)rerelease/(#i)id1/(#i)pak1.pak(N.) "$1"/(#i)pak1.pak(N.))
  (( $#found )) && print -r -- "${found[1]}"
}

dir_has_temp_files() {
  setopt local_options extended_glob
  local d=$1 f
  [[ -d "$d" ]] || return 1
  for f in "$d"/*.(#i)(tmp|download|downloading|part)(N.); do
    return 0
  done
  return 1
}

depot_has_temp_files() {
  setopt local_options extended_glob
  local d=$1 sub
  dir_has_temp_files "$d" && return 0
  for sub in "$d"/(#i)id1(N/) "$d"/(#i)rerelease(N/) "$d"/(#i)rerelease/(#i)id1(N/); do
    dir_has_temp_files "$sub" && return 0
  done
  return 1
}

find_q1_pak_dir() {
  setopt local_options extended_glob
  local d=${1%/} sub f
  [[ -d "$d" ]] || return 0
  for sub in "$d"/(#i)id1(N/) "$d"/(#i)rerelease/(#i)id1(N/); do
    for f in "$sub"/(#i)pak[01].pak(N.) "$sub"/*.(#i)(tmp|download|downloading|part)(N.); do
      print -r -- "${sub:A}"
      return 0
    done
  done
  for f in "$d"/(#i)pak[01].pak(N.); do
    print -r -- "${d:A}"
    return 0
  done
}

probe_q1_depot_dir() {
  setopt local_options extended_glob
  local d=$1 pdir="" f0="" f1=""
  local -a f0s=() f1s=() invalid=() missing=()
  local -i valid=0 present=0 bytes=0 mtime=0 sz=0 mt=0
  DEPOT_IS=absent DEPOT_PAKS=0 DEPOT_BYTES=0 DEPOT_MTIME=0 DEPOT_HAS_TEMP=0 DEPOT_MESSAGE="" DEPOT_PAK0="" DEPOT_PAK1=""
  [[ -n "$d" && -d "$d" ]] || return 1
  if depot_has_temp_files "$d"; then
    DEPOT_HAS_TEMP=1
  fi
  pdir=$(find_q1_pak_dir "$d")
  if [[ -n "$pdir" ]]; then
    f0s=("$pdir"/(#i)pak0.pak(N.[1]))
    f1s=("$pdir"/(#i)pak1.pak(N.[1]))
    if (( $#f0s )); then
      f0="$f0s[1]"
      present=$((present + 1))
      sz=$(file_size "$f0"); bytes=$((bytes + sz))
      mt=$(file_mtime "$f0"); (( mt <= mtime )) || mtime=$mt
      if pak_valid "$f0"; then
        valid=$((valid + 1))
        DEPOT_PAK0="$f0"
      else
        invalid+=("pak0.pak")
      fi
    else
      missing+=("pak0.pak")
    fi
    if (( $#f1s )); then
      f1="$f1s[1]"
      present=$((present + 1))
      sz=$(file_size "$f1"); bytes=$((bytes + sz))
      mt=$(file_mtime "$f1"); (( mt <= mtime )) || mtime=$mt
      if pak_valid "$f1" && pak_has "$f1" maps/e2m1.bsp; then
        valid=$((valid + 1))
        DEPOT_PAK1="$f1"
      else
        invalid+=("pak1.pak")
      fi
    else
      missing+=("pak1.pak")
    fi
  fi
  DEPOT_BYTES=$bytes
  DEPOT_MTIME=$mtime
  DEPOT_PAKS=$valid
  if (( DEPOT_HAS_TEMP )); then
    DEPOT_IS=downloading
    DEPOT_MESSAGE="Steam depot download in progress."
  elif (( $#invalid > 0 )); then
    DEPOT_IS=invalid
    DEPOT_MESSAGE="Invalid Quake PACK file(s): ${(j:, :)invalid}."
  elif (( valid == 2 )); then
    DEPOT_IS=found
  elif (( present > 0 )); then
    DEPOT_IS=downloading
    DEPOT_MESSAGE="Waiting for ${(j:, :)missing}."
  fi
  return 0
}

resolve_q1_steam_depot() {
  if (( Q1M_DEPOT_DIR_EXPLICIT )); then
    print -r -- "$Q1M_DEPOT_DIR"
    return 0
  fi
  [[ -n "${HOME:-}" ]] || { print -r -- ""; return 0; }
  local cand best=""
  local -i best_rank=0 best_score=-1 rank score
  local DEPOT_IS DEPOT_PAKS DEPOT_BYTES DEPOT_MTIME DEPOT_HAS_TEMP DEPOT_MESSAGE DEPOT_PAK0 DEPOT_PAK1
  for cand in "${STEAM_DEPOT_DIRS[@]}"; do
    probe_q1_depot_dir "$cand" || continue
    case "$DEPOT_IS" in
      found)       rank=3; score=$DEPOT_MTIME ;;
      downloading) rank=2; score=$DEPOT_BYTES ;;
      invalid)     rank=1; score=$DEPOT_MTIME ;;
      *)           rank=0; score=0 ;;
    esac
    if (( rank > 0 && (rank > best_rank || (rank == best_rank && score > best_score)) )); then
      best="$cand"
      best_rank=$rank
      best_score=$score
    fi
  done
  if [[ -n "$best" ]]; then
    print -r -- "$best"
  elif [[ "$UNAME_S" == Darwin ]]; then
    print -r -- "$STEAM_DEPOT_DIRS[1]"
  else
    print -r -- "$STEAM_DEPOT_DIRS[2]"
  fi
}

depot_state() {
  DEPOT_DIR=$(resolve_q1_steam_depot)
  probe_q1_depot_dir "$DEPOT_DIR" || true
}

steam_app_state() {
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

pref_default() {
  case "$1" in
    fps)           print -r -- 308 ;;
    metal_hud)     print -r -- 0 ;;
    skip_launcher) print -r -- 0 ;;
    debug_logging) print -r -- 0 ;;
    game)          print -r -- qw ;;
    *)             return 1 ;;
  esac
}

pref_valid() {
  case "$1" in
    fps)                                   [[ "$2" == (154|231|308|0) ]] ;;
    metal_hud|skip_launcher|debug_logging) [[ "$2" == (0|1) ]] ;;
    game)                                  [[ "$2" == (qw|(classic|rerelease)/[^[:cntrl:]/]##) ]] ;;
    *)                                     return 1 ;;
  esac
}

pref_get() {
  local key=$1 val
  pref_default "$key" >/dev/null || die "unknown preference key: $key (expected fps, metal_hud, skip_launcher, debug_logging, or game)"
  val=$(kv_get "$Q1M_PREFS_CONF" "$key")
  case "$key:$val" in
    fps:125) val=154 ;;
    fps:250) val=231 ;;
    fps:500) val=308 ;;
  esac
  if [[ -n "$val" ]] && pref_valid "$key" "$val"; then
    print -r -- "$val"
  else
    pref_default "$key"
  fi
}

cmd_pref() {
  local arg k v
  local -a keys=() vals=()
  local -i i
  if (( $# == 0 )); then
    print -r -- "fps=$(pref_get fps)"
    print -r -- "metal_hud=$(pref_get metal_hud)"
    print -r -- "skip_launcher=$(pref_get skip_launcher)"
    print -r -- "debug_logging=$(pref_get debug_logging)"
    print -r -- "game=$(pref_get game)"
    return 0
  fi
  case "$1" in
    get)
      shift
      if (( $# == 0 )); then
        print -r -- "fps=$(pref_get fps)"
        print -r -- "metal_hud=$(pref_get metal_hud)"
        print -r -- "skip_launcher=$(pref_get skip_launcher)"
        print -r -- "debug_logging=$(pref_get debug_logging)"
        print -r -- "game=$(pref_get game)"
      elif (( $# == 1 )); then
        pref_get "$1"
      else
        die "usage: q1-metal.zsh pref [get [key] | set key=val ... | <key> [value]]"
      fi
      return 0 ;;
    set)
      shift
      (( $# >= 1 )) || die "usage: q1-metal.zsh pref set key=val ..."
      if (( $# == 2 )) && [[ "$1" != *=* ]]; then
        keys=("$1"); vals=("$2")
      else
        for arg in "$@"; do
          [[ "$arg" == *=* ]] || die "usage: q1-metal.zsh pref set key=val ..."
          keys+=("${arg%%=*}")
          vals+=("${arg#*=}")
        done
      fi ;;
    *)
      if (( $# == 1 )) && [[ "$1" != *=* ]]; then
        pref_get "$1"
        return 0
      elif (( $# == 2 )) && [[ "$1" != *=* ]]; then
        keys=("$1"); vals=("$2")
      else
        for arg in "$@"; do
          [[ "$arg" == *=* ]] || die "usage: q1-metal.zsh pref <key> <value>"
          keys+=("${arg%%=*}")
          vals+=("${arg#*=}")
        done
      fi ;;
  esac
  for (( i = 1; i <= $#keys; i++ )); do
    k=$keys[i]; v=$vals[i]
    pref_default "$k" >/dev/null || die "unknown preference key: $k (expected fps, metal_hud, skip_launcher, debug_logging, or game)"
    pref_valid "$k" "$v" || die "invalid value '$v' for preference $k"
  done
  for (( i = 1; i <= $#keys; i++ )); do
    kv_set "$Q1M_PREFS_CONF" "$keys[i]" "$vals[i]"
  done
}

discover_config_in_dir() {
  setopt local_options extended_glob
  local cand=$1 label=$2 skip=$3 resolved f mt best_mt=-1
  local -a cfgs=()
  [[ -n "$cand" && -d "$cand" ]] || return 0
  resolved=${cand:A}
  [[ "$resolved" != "$skip" ]] || return 0
  [[ -z "${_CFG_SEEN[$resolved]:-}" ]] || return 0
  _CFG_SEEN[$resolved]=1
  cfgs=("$resolved"/*.(#i)cfg(N.))
  (( $#cfgs > 0 )) || return 0
  for f in "${cfgs[@]}"; do
    mt=$(file_mtime "$f")
    (( mt <= best_mt )) || best_mt=$mt
  done
  if (( best_mt > _CFG_BEST_MTIME )); then
    _CFG_BEST_MTIME=$best_mt
    DETECTED_CONFIG_DIR="$resolved"
    DETECTED_CONFIG_LABEL="$label"
    DETECTED_CONFIG_COUNT=$#cfgs
  fi
}

discover_config() {
  DETECTED_CONFIG_DIR=""
  DETECTED_CONFIG_LABEL=""
  DETECTED_CONFIG_COUNT=0
  local skip="${Q1M_GAME:A}/ezquake/configs"
  local -A _CFG_SEEN=()
  local -i _CFG_BEST_MTIME=-1
  local src_path=$(conf_get source_path)

  discover_config_in_dir "$WORK/q1/nquake/ezquake/configs" "nQuake (glmt)" "$skip"
  if [[ -n "${HOME:-}" ]]; then
    discover_config_in_dir "$HOME/.ezquake/configs" "ezQuake (~/.ezquake)" "$skip"
    discover_config_in_dir "$HOME/.ezquake/ezquake/configs" "ezQuake (~/.ezquake)" "$skip"
    discover_config_in_dir "$HOME/Library/Application Support/ezQuake/configs" "ezQuake (Application Support)" "$skip"
    discover_config_in_dir "$HOME/Library/Application Support/ezQuake/ezquake/configs" "ezQuake (Application Support)" "$skip"
  fi
  if [[ -n "$src_path" && -d "$src_path" ]]; then
    discover_config_in_dir "$src_path/ezquake/configs" "Existing Quake folder" "$skip"
  fi
  if [[ -n "${STEAM_FOUND_DIR:-}" && -d "$STEAM_FOUND_DIR" ]]; then
    discover_config_in_dir "$STEAM_FOUND_DIR/ezquake/configs" "Steam" "$skip"
  fi
}

resolve_config_dir() {
  setopt local_options extended_glob
  local raw=${1:-} resolved cand
  local -a cfgs=()
  [[ -n "$raw" && -d "$raw" ]] || die "config directory does not exist: ${raw:-<empty>}"
  resolved=${raw:A}
  for cand in "$resolved"/(#i)ezquake/(#i)configs(N/) "$resolved"/(#i)configs(N/); do
    cfgs=("$cand"/*.(#i)cfg(N.))
    if (( $#cfgs > 0 )); then
      print -r -- "${cand:A}"
      return 0
    fi
  done
  cfgs=("$resolved"/*.(#i)cfg(N.))
  if (( $#cfgs > 0 )); then
    print -r -- "$resolved"
    return 0
  fi
  die "no .cfg files found in $resolved"
}

cmd_pro_defaults() {
  q1m_running && die "ezQuake (metal) runs: quit it before changing its config"
  local busy=$(busy_step)
  [[ -z "$busy" ]] || die "a step runs already ($busy): wait for it"
  write_pro_defaults "$Q1M_GAME"
  kv_set "$Q1M_CONFIG_CONF" pro_defaults 1
  say "applied pro defaults to $Q1M_GAME/qw/quakemetal-pro.cfg"
}

write_pro_defaults() {
  local dst="$1/qw"
  local pro="$dst/quakemetal-pro.cfg"
  local auto="$dst/autoexec.cfg"
  mkdir -p "$dst"
  cat >"$pro.new" <<'DEFAULTS'
ruleset "smackdown"
cl_independentPhysics "1"
cl_physfps "0"
cl_physfps_spectator "77"
cl_earlypackets "1"
cl_c2spps "0"
cl_nolerp "0"
cl_nopred "0"
cl_fakeshaft "1"
cl_fakeshaft_extra_updates "1"
cl_pext "1"
cl_pext_floatcoords "0"
cl_sv_packetsync "0"
cl_pext_256packetentities "1"
cl_pext_chunkeddownloads "1"
cl_pext_limits "1"
rate "50000"
sb_autoupdate "1"
sb_listcache "1"
sb_hidedead "1"
sb_hideempty "0"
sb_sourcemark "Europe"
sb_sourcemark "North America"
sb_sourcemark "QuakeWorld.nu"
sb_sourcemark "Asgaard"
sb_sourcemark "QuakeServers.net"
menu_botmatch_gamedir "qw"
menu_botmatch_mod_old "0"
alias addbot "cmd botcmd addbot %1"
alias removebot "cmd botcmd removebot"
alias botskill "cmd botcmd skill %1"
enemyskin "player_lgtgreen"
teamskin "player_silver"
r_fullbrightSkins "1"
r_skincolormode "5"
r_enemyskincolor "0 255 0"
noskins "0"
cl_deadbodyFilter "1"
cl_gibFilter "1"
cl_muzzleflash "0"
fov "110"
default_fov "110"
scr_zoomfov "75"
scr_zoomsensitivity "1"
in_raw "1"
m_yaw "0.022"
m_pitch "0.022"
m_accel "0"
m_filter "0"
scr_newhud "1"
vid_conscale "2"
crosshair "1"
crosshairimage "10"
crosshaircolor "0 255 0"
crosshairsize "1"
crosshairalpha "1"
crosshairscale "0"
cl_bob "0"
cl_rollangle "0"
v_gunkick "0"
v_viewheight "0"
r_drawviewmodel "1"
r_viewmodelSize "0.55"
r_viewmodeloffset "0"
r_viewmodellastfired "0"
r_viewpreselgun "1"
gl_texturemode_viewmodels "GL_LINEAR"
gl_loadlitfiles "0"
gl_flashblend "1"
gl_powerupshells "1"
r_powerupGlow "0"
gl_coronas "0"
gl_outline "0"
gl_simpleitems "0"
gl_lightmode "0"
gl_modulate "1.5"
gl_gamma "1"
gl_contrast "1.5"
gl_max_size "2048"
gl_picmip "0"
r_fullbright "1"
r_remove_collinear_vertices "1"
r_dynamic "2"
vid_software_palette "0"
vid_hwgammacontrol "0"
gl_texturemode "GL_LINEAR_MIPMAP_LINEAR"
gl_anisotropy "16"
DEFAULTS
  if [[ -f "$dst/nquake_default.cfg" ]]; then
    LC_ALL=C awk '/^hud_[a-zA-Z0-9_]+[[:blank:]]+"[^";]*"[[:space:]]*$/ { sub(/\r$/, ""); print }' "$dst/nquake_default.cfg" >>"$pro.new"
  fi
  mv -f "$pro.new" "$pro"
  if [[ "${2:-}" == preset ]]; then
    print -r -- "exec quakemetal-pro.cfg" >>"$1/ezquake/configs/preset.cfg"
    return
  fi
  if [[ -f "$auto" ]]; then
    if ! grep -qiE '^[[:space:]]*exec[[:space:]]+"?quakemetal-pro\.cfg"?([[:space:]]|$)' "$auto"; then
      [[ -e "$auto.bak" ]] || cp -f "$auto" "$auto.bak" || die "could not back up $auto"
      {
        cat "$auto"
        print -r -- ""
        print -r -- "exec quakemetal-pro.cfg"
      } >"$auto.new" && mv -f "$auto.new" "$auto"
    fi
  else
    print -r -- "exec quakemetal-pro.cfg" >"$auto.new" && mv -f "$auto.new" "$auto"
  fi
}

cmd_import_config() {
  setopt local_options extended_glob
  local src_dir="" dst="$Q1M_GAME/ezquake/configs" f
  local -a cfgs=()
  q1m_running && die "ezQuake (metal) runs: quit it before changing its config"
  local busy=$(busy_step)
  [[ -z "$busy" ]] || die "a step runs already ($busy): wait for it"
  if [[ -n "${1:-}" ]]; then
    src_dir=$(resolve_config_dir "$1")
  else
    steam_quake_probe
    discover_config
    [[ -n "$DETECTED_CONFIG_DIR" ]] || die "no ezQuake config found to import (pass a directory to import-config <dir>)"
    src_dir="$DETECTED_CONFIG_DIR"
  fi
  [[ "${src_dir:A}" != "${dst:A}" ]] || die "config source is already $dst"
  cfgs=("$src_dir"/*.(#i)cfg(N.))
  (( $#cfgs > 0 )) || die "no .cfg files found in $src_dir"
  mkdir -p "$dst"
  for f in "${cfgs[@]}"; do
    if [[ -f "$dst/${f:t}" && ! -e "$dst/${f:t}.bak" ]]; then
      cp -f "$dst/${f:t}" "$dst/${f:t}.bak" || die "could not back up existing ${f:t} in $dst"
    fi
    cp -f "$f" "$dst/${f:t}" || die "could not copy ${f:t} from $src_dir"
  done
  kv_set "$Q1M_CONFIG_CONF" config_source "$src_dir"
  say "imported $#cfgs config file(s) from $src_dir"
}

cmd_open_config() {
  local dir="$Q1M_GAME/ezquake/configs"
  mkdir -p "$dir"
  if [[ -n "${Q1M_OPEN:-}" ]]; then
    "$Q1M_OPEN" "$dir"
  elif [[ "$UNAME_S" == Darwin ]]; then
    open "$dir"
  fi
  print -r -- "$dir"
}

extra_bottles() {
  local -a list=()
  local b seen="${BOTTLE:A}"
  if (( ${+Q1M_EXTRA_BOTTLES} )); then
    [[ -z "$Q1M_EXTRA_BOTTLES" ]] || list=("${(@s.:.)Q1M_EXTRA_BOTTLES}")
  elif [[ -n "${QOM_ROOT:-}" ]]; then
    list=("$QOM_ROOT/old/QL on Mac/bottle")
  elif [[ -n "${HOME:-}" ]]; then
    list=(
      "$HOME/Library/Application Support/$QOM_NAME/bottle"
      "$HOME/Library/Application Support/QL on Mac/bottle"
    )
    local xo
    for xo in "$HOME/Library/Application Support/CrossOver/Bottles"/*(N/); do
      list+=("$xo")
    done
  fi
  for b in "${list[@]}"; do
    [[ -n "$b" && -d "$b" ]] || continue
    [[ "${b:A}" != "$seen" ]] || continue
    print -r -- "$b"
  done
}

steam_manifest_state() {
  local manifest="$1" flags
  [[ -f "$manifest" ]] || { print -r -- none; return 0; }
  flags=$(awk -F'"' '$2 == "StateFlags" { print $4; exit }' "$manifest" 2>/dev/null)
  [[ "$flags" == <-> ]] || { print -r -- installing; return 0; }
  if (( (flags & 4) != 0 && (flags & (256|1024|131072|524288|1048576|2097152|4194304)) == 0 )); then
    print -r -- ready
  else
    print -r -- installing
  fi
}

steam_quake_probe() {
  STEAM_IS=absent
  STEAM_FOUND_DIR=""
  STEAM_FOUND_MANIFEST=""
  local manifest="$STEAM_DIR/steamapps/appmanifest_$STEAM_QUAKE_APPID.acf" mstate b s g m
  if [[ -n "$(find_pak1 "$STEAM_QUAKE_DIR" 2>/dev/null)" ]]; then
    mstate=$(steam_manifest_state "$manifest")
    STEAM_FOUND_DIR="$STEAM_QUAKE_DIR"
    STEAM_FOUND_MANIFEST="$manifest"
    if [[ "$mstate" == ready || "$mstate" == none ]]; then
      STEAM_IS=found
    else
      STEAM_IS=installing
    fi
    return 0
  fi
  for b in ${(f)"$(extra_bottles)"}; do
    [[ -n "$b" ]] || continue
    s="$b/drive_c/Program Files (x86)/Steam"
    g="$s/steamapps/common/Quake"
    m="$s/steamapps/appmanifest_$STEAM_QUAKE_APPID.acf"
    if [[ -n "$(find_pak1 "$g" 2>/dev/null)" ]]; then
      mstate=$(steam_manifest_state "$m")
      if [[ "$mstate" == ready || "$mstate" == none ]]; then
        STEAM_IS=found
        STEAM_FOUND_DIR="$g"
        STEAM_FOUND_MANIFEST="$m"
        return 0
      fi
    fi
  done
  local native_steam="${Q1M_STEAM_NATIVE:-${HOME:+$HOME/Library/Application Support/Steam}}"
  if [[ -n "$native_steam" && -d "$native_steam/steamapps" ]]; then
    g="$native_steam/steamapps/common/Quake"
    m="$native_steam/steamapps/appmanifest_$STEAM_QUAKE_APPID.acf"
    if [[ -n "$(find_pak1 "$g" 2>/dev/null)" ]]; then
      mstate=$(steam_manifest_state "$m")
      if [[ "$mstate" == ready || "$mstate" == none ]]; then
        STEAM_IS=found
        STEAM_FOUND_DIR="$g"
        STEAM_FOUND_MANIFEST="$m"
        return 0
      fi
    fi
  fi
  if ! engine_ok; then STEAM_IS=no-engine
  elif ! glmt_installed; then STEAM_IS=no-glmt
  elif [[ ! -f "$BOTTLE/system.reg" ]]; then STEAM_IS=no-bottle
  elif [[ ! -f "$STEAM_DIR/steam.exe" ]]; then STEAM_IS=no-steam
  elif [[ -f "$manifest" ]]; then
    STEAM_IS=installing
    STEAM_FOUND_DIR="$STEAM_QUAKE_DIR"
    STEAM_FOUND_MANIFEST="$manifest"
  else
    STEAM_IS=absent
  fi
}

busy_step() {
  local step= pid=
  [[ -f "$Q1M_STATE/busy" ]] || return 0
  read -r step pid <"$Q1M_STATE/busy" || true
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && print -r -- "$step"
  return 0
}
note_of() { cat "$Q1M_STATE/$1" 2>/dev/null || true; }
set_note() { mkdir -p "$Q1M_STATE"; if [[ -n "$2" ]]; then print -r -- "$2" >"$Q1M_STATE/$1"; else rm -f "$Q1M_STATE/$1"; fi; }
size_of() { [[ -f "$1" ]] && wc -c <"$1" | tr -d ' ' || print 0; }

nq_paths() { awk '!/^#/ && NF >= 3 { sub(/^[^ ]+ [^ ]+ /, ""); print }' "$NQUAKE_LIST"; }
nq_total() { awk '!/^#/ && NF >= 3 { n += $2 } END { printf "%.0f\n", n }' "$NQUAKE_LIST"; }
nq_wrong() {
  local f sums="$NQ_DIST/.sums"
  ( cd "$NQ_DIST" && nq_paths | while IFS= read -r f; do [[ -f "$f" ]] && print -rn -- "$f"$'\0'; done |
      xargs -0 -r $SHA256 ) >"$sums" 2>/dev/null || true
  awk -v sums="$sums" 'BEGIN { while ((getline line < sums) > 0) have[substr(line, 67)] = substr(line, 1, 64) }
       !/^#/ && NF >= 3 { sum = $1; sub(/^[^ ]+ [^ ]+ /, ""); if (have[$0] != sum) print }' "$NQUAKE_LIST"
  rm -f "$sums"
}
url_path() {
  setopt local_options no_multibyte
  local s="$1" out= c i
  for (( i = 1; i <= $#s; i++ )); do
    c="$s[i]"
    if [[ "$c" == [A-Za-z0-9._~/-] ]]; then out+="$c"; else out+="%$(printf '%02X' "'$c")"; fi
  done
  print -r -- "$out"
}

fetch_nquake() {
  local base="$NQUAKE_URL" conf="$NQ_DIST/.fetch" need=() f count curl_pid rc=0 q
  [[ -r "$NQUAKE_LIST" ]] || die "no list of nQuake's files: $NQUAKE_LIST"
  count=$(nq_paths | wc -l | tr -d ' ')
  (( count > 0 )) || die "the list of nQuake's files is empty: $NQUAKE_LIST"
  [[ -n "${Q1M_NQUAKE_LIST:-}${Q1_NQUAKE_LIST:-}" ]] || grep -q "^$PAK0_SHA256 [0-9]* qsw106/ID1/PAK0.PAK\$" "$NQUAKE_LIST" ||
    die "$NQUAKE_LIST does not list id's shareware pak0.pak ($PAK0_SHA256)"
  command -v curl >/dev/null || die "curl is needed to fetch nQuake's files"
  [[ "$base" != /* ]] || base="file://$(url_path "$base")"
  mkdir -p "$NQ_DIST"
  find "$NQ_DIST" -type f -name '*.part' -exec rm -f {} +
  need=("${(@f)$(nq_wrong)}"); need=(${need:#})
  if (( $#need )); then
    say "fetching nQuake's files: $#need of $count ($(( ($(nq_total) + 500000) / 1000000 )) MB in all)"
    for f in $need; do
      q="${${NQ_DIST//\\/\\\\}//\"/\\\"}/${${f//\\/\\\\}//\"/\\\"}"
      print -r -- "url = \"$base/$(url_path "$f")\""
      print -r -- "output = \"$q.part\""
    done >"$conf"
    curl --fail --silent --show-error --location --retry 3 --retry-delay 1 --connect-timeout 20 \
      --parallel --parallel-max 4 --create-dirs -K "$conf" >&2 &
    curl_pid=$!
    trap 'kill $curl_pid 2>/dev/null; exit 143' TERM INT HUP
    wait $curl_pid || rc=$?
    trap - TERM INT HUP
    rm -f "$conf"
    for f in $need; do [[ ! -f "$NQ_DIST/$f.part" ]] || mv -f "$NQ_DIST/$f.part" "$NQ_DIST/$f"; done
    need=("${(@f)$(nq_wrong)}"); need=(${need:#})
    if (( $#need )); then
      for f in $need; do rm -f "$NQ_DIST/$f"; done
      die "nQuake's files did not all arrive: $#need of $count are missing or not the listed ones (the first: ${need[1]}; curl ended with $rc)"
    fi
  fi
  ( cd "$NQ_DIST" && find . -type f | sed 's|^\./||' | sort >"$NQ_DIST/.have" && nq_paths | sort >"$NQ_DIST/.listed" &&
      comm -23 .have .listed | while IFS= read -r f; do [[ "$f" == .have || "$f" == .listed ]] || rm -f -- "$f"; done
      rm -f .have .listed )
}

mouse_lines() {
  print -r -- "sensitivity \"$QL_SENSITIVITY\"
m_yaw \"$QL_M_YAW\"
m_pitch \"$QL_M_PITCH\"
m_accel \"0\"
m_filter \"0\"
in_raw \"1\"
fov \"$QL_FOV\"
default_fov \"$QL_FOV\"
scr_zoomfov \"$QL_ZOOMFOV\"
scr_zoomsensitivity \"$QL_ZOOMSENSITIVITY\""
}

install_nquake_data() {
  local dist="$NQ_DIST" tmp="${Q1M_GAME:h}/.${Q1M_GAME:t}.new" f
  if [[ -f "$Q1M_GAME/id1/pak0.pak" && "$(cat "$Q1M_GAME/.q1-data" 2>/dev/null)" == "$NQUAKE_COMMIT" ]]; then
    say "nQuake's files are in $Q1M_GAME"
    return 0
  fi
  mkdir -p "${Q1M_GAME:h}" "$DOWNLOADS"
  fetch_nquake
  rm -rf "$tmp"
  mkdir -p "$tmp"
  cp -R "$dist/gpl/." "$tmp/"
  cp -R "$dist/non-gpl/." "$tmp/"
  cp "$dist/qsw106/ID1/PAK0.PAK" "$tmp/id1/pak0.pak"
  cp "$dist/qsw106/SLICNSE.TXT" "$tmp/id1/SLICNSE.TXT"
  rm -f "$tmp/ezquake.exe" "$tmp/ezquake/sb/wget.exe"
  for f in "$tmp"/*.txt(N) "$tmp"/id1/*.txt(N) "$tmp"/qw/*.txt(N) "$tmp"/ezquake/cfg/*(N.) "$tmp"/ezquake/configs/*(N.) "$tmp"/ezquake/sb/*(N.) "$tmp"/ezquake/*.txt(N); do
    LC_ALL=C tr -d '\r' <"$f" >"$f.unix" && mv -f "$f.unix" "$f"
  done
  mkdir -p "$tmp/ezquake/configs"
  cat >"$tmp/ezquake/configs/preset.cfg" <<'EOF'
m_pitch "0.022"

bind w "+forward"
bind s "+back"
bind a "+moveleft"
bind d "+moveright"
bind space "+jump"
EOF
  for f in ${=Q1M_ZOOM_KEYS}; do
    print -r -- "bind $f \"+zoom\"" >>"$tmp/ezquake/configs/preset.cfg"
  done
  { print -r -- ""; mouse_lines; } >>"$tmp/ezquake/configs/preset.cfg"
  write_pro_defaults "$tmp" preset
  if [[ -d "$Q1M_GAME" ]]; then
    [[ ! -d "$Q1M_GAME/ezquake/configs" ]] || cp -R "$Q1M_GAME/ezquake/configs/." "$tmp/ezquake/configs/"
    if [[ -f "$Q1M_GAME/id1/pak1.pak" ]]; then
      copy_file "$Q1M_GAME/id1/pak1.pak" "$tmp/id1/pak1.pak"
      if [[ -f "$tmp/id1/gpl_maps.pk3" ]]; then
        mkdir -p "$tmp/id1/without-pak1"
        mv "$tmp/id1/gpl_maps.pk3" "$tmp/id1/without-pak1/"
      fi
    fi
    mv "$Q1M_GAME" "${Q1M_GAME}.before.$(date +%Y%m%d-%H%M%S)"
  fi
  print -r -- "$NQUAKE_COMMIT" >"$tmp/.q1-data"
  mv "$tmp" "$Q1M_GAME"
  say "the game folder: $Q1M_GAME"
}

need_base() {
  [[ ! -f "$Q1M_GAME/id1/pak0.pak" ]] || return 0
  if [[ "${1:-}" != depot ]] && seed_game_from_q1; then
    return 0
  fi
  mkdir -p "$Q1M_STATE"
  print -r -- "use-free $$" >"$Q1M_STATE/busy"
  set_note free_message ""
  local child rc try
  for try in 1 2; do
    rc=0
    ( install_nquake_data ) &
    child=$!
    trap 'kill $child 2>/dev/null; wait $child 2>/dev/null; exit 143' TERM INT HUP
    wait $child || rc=$?
    trap - TERM INT HUP
    (( rc )) || break
    rm -rf "${Q1M_GAME:h}/.${Q1M_GAME:t}.new"
  done
  if (( rc )); then
    rm -f "$Q1M_STATE/busy"
    set_note free_message "The download stopped. Check the network connection."
    die "nQuake's files did not arrive"
  fi
  rm -f "$Q1M_STATE/busy"
}

full_in() {
  copy_file "$Q1M_PAK1_KEPT" "$Q1M_GAME/id1/pak1.pak"
  if [[ -f "$Q1M_GAME/id1/gpl_maps.pk3" ]]; then
    mkdir -p "$Q1M_GAME/id1/without-pak1"
    mv "$Q1M_GAME/id1/gpl_maps.pk3" "$Q1M_GAME/id1/without-pak1/"
  fi
}

full_out() {
  if [[ -f "$Q1M_GAME/id1/pak1.pak" && ! -f "$Q1M_PAK1_KEPT" ]]; then
    mkdir -p "${Q1M_PAK1_KEPT:h}"
    mv "$Q1M_GAME/id1/pak1.pak" "$Q1M_PAK1_KEPT"
  fi
  rm -f "$Q1M_GAME/id1/pak1.pak"
  [[ ! -f "$Q1M_GAME/id1/without-pak1/gpl_maps.pk3" ]] || mv "$Q1M_GAME/id1/without-pak1/gpl_maps.pk3" "$Q1M_GAME/id1/"
}

choose_source() {
  mkdir -p "${Q1M_SOURCE_FILE:h}"
  print -r -- "$1" >"$Q1M_SOURCE_FILE.new" && mv -f "$Q1M_SOURCE_FILE.new" "$Q1M_SOURCE_FILE"
  conf_set source "$1"
}

keep_pak1() {
  local from="$1"
  pak_has "$from" maps/e2m1.bsp || return 1
  mkdir -p "${Q1M_PAK1_KEPT:h}" "$Q1M_STATE"
  print -r -- "use-folder $$" >"$Q1M_STATE/busy"
  copy_file "$from" "$Q1M_PAK1_KEPT.new"
  mv -f "$Q1M_PAK1_KEPT.new" "$Q1M_PAK1_KEPT"
  rm -f "$Q1M_STATE/busy"
}

look_at_folder() {
  pak="$(find_pak1 "$1" 2>/dev/null || true)"
  if [[ -z "$pak" ]]; then fstate=missing fmessage="No pak1.pak in that folder."
  elif ! pak_has "$pak" maps/e2m1.bsp; then fstate=missing fmessage="That pak1.pak is not the full game's."
  else fstate=ok fmessage="pak1.pak found."
  fi
}

check_folder() {
  local dir="${1:-}" pak fstate fmessage
  [[ -n "$dir" ]] || die "usage: q1-metal.zsh check folder <dir>"
  dir="${dir:A}"
  look_at_folder "$dir"
  print -r -- "folder=$dir"
  print -r -- "folder_state=$fstate"
  print -r -- "folder_message=$fmessage"
}

source_status() {
  setopt local_options extended_glob
  local chosen="$(cat "$Q1M_SOURCE_FILE" 2>/dev/null || true)" busy="$(busy_step)"
  [[ -n "$chosen" ]] || chosen="$(conf_get source)"
  local kind=unknown data= ready=0 folder="$(note_of folder)" fstate=none free=absent pak
  local in_use_path="" in_use_label="" home_cfg_present=no depot_msg=""
  local -a home_cfgs=()
  depot_state
  steam_quake_probe
  discover_config
  if [[ -f "$Q1M_GAME/id1/pak0.pak" ]]; then
    data="$Q1M_GAME"
    [[ -f "$Q1M_GAME/id1/pak1.pak" ]] && kind=full || kind=free
  fi
  case "$chosen" in
    depot|steam|folder) [[ "$kind" == full ]] && ready=1 ;;
    free) [[ "$kind" == free ]] && ready=1 ;;
  esac
  if (( ready )); then
    in_use_path="$(conf_get source_path)"
    in_use_label="$(conf_get source_label)"
    [[ -n "$in_use_path" ]] || in_use_path="$data"
    if [[ -z "$in_use_label" ]]; then
      case "$chosen" in
        depot)  in_use_label="Steam (macOS)" ;;
        steam)  in_use_label="Steam" ;;
        folder) in_use_label="Existing Quake folder" ;;
        free)   in_use_label="nQuake Shareware (Free)" ;;
      esac
    fi
  fi
  if [[ -d "$Q1M_GAME/ezquake/configs" ]]; then
    home_cfgs=("$Q1M_GAME/ezquake/configs"/*.(#i)cfg(N.[1]))
    (( $#home_cfgs > 0 )) && home_cfg_present=yes
  fi
  depot_msg="$DEPOT_MESSAGE"
  [[ -n "$depot_msg" ]] || depot_msg="$(conf_get depot_error)"
  print -r -- "ready=$ready"
  print -r -- "source=$chosen"
  print -r -- "data=$data"
  print -r -- "data_kind=$kind"
  print -r -- "in_use_path=$in_use_path"
  print -r -- "in_use_label=$in_use_label"
  print -r -- "depot=$DEPOT_IS"
  print -r -- "depot_state=$DEPOT_IS"
  print -r -- "depot_dir=$DEPOT_DIR"
  print -r -- "depot_paks=$DEPOT_PAKS"
  print -r -- "depot_bytes=$DEPOT_BYTES"
  print -r -- "depot_message=$depot_msg"
  print -r -- "steam=$STEAM_IS"
  if [[ "$STEAM_IS" == found || "$STEAM_IS" == installing ]]; then
    print -r -- "steam_dir=$STEAM_FOUND_DIR"
    if [[ "$STEAM_IS" == installing && -f "$STEAM_FOUND_MANIFEST" ]]; then
      print -r -- "steam_bytes=$(awk -F'"' '$2 == "BytesDownloaded" { print $4; exit }' "$STEAM_FOUND_MANIFEST")"
      print -r -- "steam_total=$(awk -F'"' '$2 == "BytesToDownload" { print $4; exit }' "$STEAM_FOUND_MANIFEST")"
    fi
  fi
  print -r -- "steam_app=$(steam_app_state)"
  if [[ -n "$folder" ]]; then
    pak="$(find_pak1 "$folder" 2>/dev/null || true)"
    if [[ "$busy" == use-folder ]]; then fstate=importing
    elif [[ -n "$pak" ]] && pak_has "$pak" maps/e2m1.bsp; then fstate=ok
    else fstate=missing
    fi
    print -r -- "folder=$folder"
    if [[ "$fstate" == importing ]]; then
      print -r -- "import_bytes=$(size_of "$Q1M_PAK1_KEPT.new")"
      print -r -- "import_total=$(size_of "$pak")"
    fi
  fi
  if [[ "$busy" == use-depot ]]; then
    print -r -- "import_bytes=$(( $(file_size "$Q1M_GAME/id1/pak0.pak.new") + $(file_size "$Q1M_GAME/id1/pak1.pak.new") ))"
    print -r -- "import_total=$(conf_get import_total)"
  fi
  print -r -- "folder_state=$fstate"
  print -r -- "imported_from=$(note_of imported_from)"
  print -r -- "folder_message=$(note_of folder_message)"
  if [[ "$busy" == use-free ]]; then
    free=downloading
    local total=$(nq_total) got="$(du -sk "$NQ_DIST" 2>/dev/null | cut -f1 || true)"
    got=$(( ${got:-0} * 1024 ))
    print -r -- "free_bytes=$(( got < total ? got : total ))"
    print -r -- "free_total=$total"
  elif [[ -n "$data" ]]; then free=ready
  elif [[ -n "$(note_of free_message)" ]]; then free=failed
  fi
  print -r -- "free=$free"
  print -r -- "free_message=$(note_of free_message)"
  print -r -- "home_config_dir=$Q1M_GAME/ezquake/configs"
  print -r -- "home_config_present=$home_cfg_present"
  print -r -- "detected_config_dir=$DETECTED_CONFIG_DIR"
  print -r -- "detected_config_label=$DETECTED_CONFIG_LABEL"
  print -r -- "detected_config_count=$DETECTED_CONFIG_COUNT"
  print -r -- "imported_config_from=$(kv_get "$Q1M_CONFIG_CONF" config_source)"
  print -r -- "pro_defaults_applied=$(kv_get "$Q1M_CONFIG_CONF" pro_defaults)"
  print -r -- "pref_fps=$(pref_get fps)"
  print -r -- "pref_metal_hud=$(pref_get metal_hud)"
  print -r -- "pref_skip_launcher=$(pref_get skip_launcher)"
  print -r -- "pref_debug_logging=$(pref_get debug_logging)"
  print -r -- "pref_game=$(pref_get game)"
  print -r -- "busy=$busy"
}

use_depot_dir() {
  setopt localtraps
  local target_dir="${1:-}" sz0 sz1 total
  if [[ -n "$target_dir" ]]; then
    [[ -d "$target_dir" ]] || die "Steam depot directory does not exist: $target_dir"
    target_dir="${target_dir:A}"
    probe_q1_depot_dir "$target_dir" || true
  else
    depot_state
    target_dir="$DEPOT_DIR"
  fi
  if [[ "$DEPOT_IS" != found || -z "$DEPOT_PAK0" || -z "$DEPOT_PAK1" ]]; then
    local reason="${DEPOT_MESSAGE:-Steam depot 2310/2311 is not ready ($DEPOT_IS). Run download_depot 2310 2311 in Steam console.}"
    conf_set depot_error "$reason"
    die "$reason (depot=$DEPOT_IS in ${target_dir:-<none>})"
  fi
  need_base depot
  mkdir -p "$Q1M_GAME/id1" "$Q1M_GAME/qw" "${Q1M_PAK1_KEPT:h}" "$Q1M_STATE"
  [[ "${DEPOT_PAK0:A}" != "${Q1M_GAME:A}/id1/pak0.pak" && "${DEPOT_PAK1:A}" != "${Q1M_GAME:A}/id1/pak1.pak" ]] ||
    die "Steam depot source is already $Q1M_GAME/id1"
  sz0=$(file_size "$DEPOT_PAK0")
  sz1=$(file_size "$DEPOT_PAK1")
  total=$((sz0 + sz1))
  trap 'rm -f "$Q1M_GAME/id1/pak0.pak.new" "$Q1M_GAME/id1/pak1.pak.new" "$Q1M_PAK1_KEPT.new" "$Q1M_STATE/busy"; conf_set import_total ""; exit 143' INT TERM HUP
  print -r -- "use-depot $$" >"$Q1M_STATE/busy"
  conf_set import_total "$total"
  conf_set depot_error ""
  print -r -- "progress=0/$total"
  if ! copy_file "$DEPOT_PAK0" "$Q1M_GAME/id1/pak0.pak.new" || ! pak_valid "$Q1M_GAME/id1/pak0.pak.new"; then
    rm -f "$Q1M_GAME/id1/pak0.pak.new" "$Q1M_STATE/busy"
    conf_set import_total ""
    conf_set depot_error "Failed to copy pak0.pak from Steam depot."
    die "failed to copy valid pak0.pak from $DEPOT_PAK0"
  fi
  print -r -- "progress=$sz0/$total"
  if ! copy_file "$DEPOT_PAK1" "$Q1M_GAME/id1/pak1.pak.new" || ! pak_valid "$Q1M_GAME/id1/pak1.pak.new"; then
    rm -f "$Q1M_GAME/id1/pak0.pak.new" "$Q1M_GAME/id1/pak1.pak.new" "$Q1M_STATE/busy"
    conf_set import_total ""
    conf_set depot_error "Failed to copy pak1.pak from Steam depot."
    die "failed to copy valid pak1.pak from $DEPOT_PAK1"
  fi
  copy_file "$Q1M_GAME/id1/pak1.pak.new" "$Q1M_PAK1_KEPT.new" || {
    rm -f "$Q1M_GAME/id1/pak0.pak.new" "$Q1M_GAME/id1/pak1.pak.new" "$Q1M_PAK1_KEPT.new" "$Q1M_STATE/busy"
    conf_set import_total ""
    die "failed to stage kept pak1.pak"
  }
  mv -f "$Q1M_GAME/id1/pak0.pak.new" "$Q1M_GAME/id1/pak0.pak"
  mv -f "$Q1M_GAME/id1/pak1.pak.new" "$Q1M_GAME/id1/pak1.pak"
  mv -f "$Q1M_PAK1_KEPT.new" "$Q1M_PAK1_KEPT"
  if [[ -f "$Q1M_GAME/id1/gpl_maps.pk3" ]]; then
    mkdir -p "$Q1M_GAME/id1/without-pak1"
    mv -f "$Q1M_GAME/id1/gpl_maps.pk3" "$Q1M_GAME/id1/without-pak1/"
  fi
  print -r -- "progress=$total/$total"
  rm -f "$Q1M_STATE/busy"
  conf_set import_total ""
  conf_set source_path "$target_dir"
  conf_set source_label "Steam (macOS)"
  choose_source depot
  say "the whole game, from Steam depot 2310/2311 ($target_dir): $Q1M_GAME"
}

use_source() {
  local what="${1:-}" dir="${2:-}" pak fstate fmessage
  [[ -z "$(busy_step)" ]] || die "a step runs already ($(busy_step)): wait for it"
  q1m_running && die "ezQuake (metal) runs: quit it first"
  case "$what" in
    none)
      rm -f "$Q1M_SOURCE_FILE"
      conf_set source ""
      conf_set source_path ""
      conf_set source_label ""
      say "the choice is forgotten; the files stay" ;;
    depot)
      use_depot_dir "$dir" ;;
    free)
      need_base
      full_out
      conf_set source_path "$Q1M_GAME"
      conf_set source_label "nQuake Shareware (Free)"
      choose_source free
      say "the shareware episode with nQuake's maps: $Q1M_GAME" ;;
    steam)
      steam_quake_probe
      [[ "$STEAM_IS" == found ]] || die "Steam's Quake is not in the bottle, or Steam is still at it ($STEAM_IS)"
      pak="$(find_pak1 "$STEAM_FOUND_DIR")"
      keep_pak1 "$pak" || die "$pak is not the registered game's pak1.pak"
      need_base
      full_in
      conf_set source_path "$STEAM_FOUND_DIR"
      conf_set source_label "Steam"
      choose_source steam
      say "the whole game, from Steam's Quake: $Q1M_GAME" ;;
    folder)
      [[ -n "$dir" ]] || die "usage: q1-metal.zsh use folder <dir>"
      dir="${dir:A}"
      set_note folder "$dir"
      look_at_folder "$dir"
      set_note folder_message "$fmessage"
      [[ -n "$pak" ]] || die "no pak1.pak in $dir or its id1"
      [[ "$fstate" == ok ]] && keep_pak1 "$pak" || die "$pak is not the registered game's pak1.pak (it has no maps/e2m1.bsp)"
      set_note imported_from "$dir"
      need_base
      full_in
      conf_set source_path "$dir"
      conf_set source_label "Existing Quake folder"
      choose_source folder
      say "the whole game, from $pak: $Q1M_GAME" ;;
    *) die "usage: q1-metal.zsh use depot [dir] | use steam | use folder <dir> | use free | use none" ;;
  esac
}

artifact() {
  local out=$1 name=$2 make=$3 kept
  shift 3
  kept="$Q1M_WORK/.cache/$name-$({
    whence -f $make build_sp
    print -rl -- "$ROOT" "$SHARED" "${LAUNCHER_ARCH[@]}" "${DEVELOPER_DIR:-}" "${SDKROOT:-}"
    cc --version
    [[ "$UNAME_S" != Darwin ]] || xcodebuild -version 2>/dev/null || true
    "${SHA256[@]}" "$@"
  } | "${SHA256[@]}" | cut -d' ' -f1)"
  if [[ ! -d "$kept" ]]; then
    mkdir -p "${kept:h}"
    rm -rf "$Q1M_WORK/.cache/$name"-*(N)
    mkdir "$kept.$$"
    $make "$kept.$$" || { rm -rf "$kept.$$"; return 1; }
    mv "$kept.$$" "$kept"
  fi
  mkdir -p "$out"
  cp -f "$kept"/* "$out/"
}

make_sp() { build_sp "$1/q1-sp"; }

make_launch() {
  cc -O2 "${LAUNCHER_ARCH[@]}" -Wall -Wextra -ffile-prefix-map="$ROOT/"= -ffile-prefix-map="$SHARED/"= \
    -o "$1/launch" "$SHARED/applauncher/applauncher.c" || die "applauncher failed to compile"
  if [[ "$UNAME_S" == Darwin ]]; then
    strip -x "$1/launch" >/dev/null 2>&1 || die "strip failed on launch"
  elif command -v strip >/dev/null 2>&1; then
    strip --strip-debug "$1/launch" >/dev/null 2>&1 || true
  fi
}

make_icon() {
  xcrun actool "$ROOT/release/AppIcon.icon" --compile "$1" --platform macosx --minimum-deployment-target 15.0 \
    --app-icon AppIcon --output-partial-info-plist "$1/partial.plist" >"$LOGS/q1-metal-build-icon.log" 2>&1 || true
  rm -rf "$1"/^(Assets.car|AppIcon.icns)(N)
  [[ -f "$1/Assets.car" && -f "$1/AppIcon.icns" ]]
}

build_sp() {
  local out=$1
  mkdir -p "${out:h}"
  cc -std=c99 -O2 "${LAUNCHER_ARCH[@]}" -Wall -Wextra -Werror -ffile-prefix-map="$ROOT/"= \
    -o "$out.$$" "$ROOT"/tools/q1-sp-*.c -lz || die "q1-sp failed to compile"
  if [[ "$UNAME_S" == Darwin ]]; then
    strip -x "$out.$$" >/dev/null 2>&1 || die "strip failed on q1-sp"
  fi
  mv -f "$out.$$" "$out"
}

find_sp() {
  local source
  SP_BIN="${Q1M_HERE:h:h}/Helpers/q1-sp"
  [[ ! -x "$SP_BIN" ]] || return 0
  SP_BIN="$Q1M_BIN/q1-sp"
  for source in "$ROOT"/tools/q1-sp*.(c|h); do
    [[ "$SP_BIN" -nt "$source" ]] || { build_sp "$SP_BIN"; return 0; }
  done
}

sp_depots() {
  local dir
  local -a depots=("${STEAM_DEPOT_DIRS[@]}")
  (( ! Q1M_DEPOT_DIR_EXPLICIT )) || depots=(${Q1M_DEPOT_DIR:+"${Q1M_DEPOT_DIR:A}"})
  for dir in "${depots[@]}"; do
    SP_SOURCES+=(depot settled "$dir")
  done
}

sp_steam() {
  local steam state
  local -a bottles=(${(f)"$(extra_bottles)"})
  for steam in "$STEAM_DIR" "${(@)^bottles}/drive_c/Program Files (x86)/Steam" \
    "${Q1M_STEAM_NATIVE:-${HOME:-}/Library/Application Support/Steam}"; do
    state=settled
    [[ "$(steam_manifest_state "$steam/steamapps/appmanifest_$STEAM_QUAKE_APPID.acf")" != installing ]] || state=growing
    SP_SOURCES+=(steam $state "$steam/steamapps/common/Quake")
  done
}

cmd_sp() {
  local SP_BIN store="${Q1M_PLAYER:A}/sp" folder="$(note_of folder)" dir="${3:+${3:A}}"
  local -a SP_SOURCES=()
  case "${1:-}:${2:-}:$#" in
    status::1)
      sp_depots
      sp_steam
      [[ -z "$folder" ]] || SP_SOURCES+=(folder settled "$folder")
      find_sp
      "$SP_BIN" status "$store" "${SP_SOURCES[@]}" ;;
    probe:?*:2)
      [[ -d "$2" ]] || die "not a folder: $2"
      find_sp
      "$SP_BIN" status "$store" folder settled "${2:A}" ;;
    import:depot:2|import:steam:2|import:(depot|folder):3)
      [[ $# == 2 || -d "$dir" ]] || die "not a folder: $3"
      case "$2:$#" in
        depot:2) sp_depots ;;
        steam:2) sp_steam ;;
        *) SP_SOURCES=("$2" settled "$dir") ;;
      esac
      find_sp
      mkdir -p "$Q1M_PLAYER"
      exec "$SP_BIN" import "$store" "${SP_SOURCES[@]}" ;;
    mod:(classic|rerelease):[34])
      [[ -d "$dir" ]] || die "not a folder: $3"
      find_sp
      mkdir -p "$Q1M_PLAYER"
      exec "$SP_BIN" mod "$store" "$2" "$dir" "${@[4,-1]}" ;;
    run:(classic|rerelease):*)
      [[ $# -ge 4 && -x "$4" ]] || die "usage: scripts/q1-metal.zsh sp run <classic|rerelease> <game> <engine> [argument]..."
      find_sp
      exec "$SP_BIN" run "$store" "$2" "$3" "${4:A}" "${@[5,-1]}" ;;
    *) die "usage: scripts/q1-metal.zsh sp status | sp probe <dir> | sp import depot [dir]|steam|folder <dir> | sp mod <classic|rerelease> <dir> [name] | sp run <classic|rerelease> <game> <engine> [argument]..." ;;
  esac
}

bundle_defaults() {
  case "${Q1M_BUNDLE:-checkout}" in
    checkout)
      BUNDLE_ROOT="$WORK"
      BUNDLE_DOWNLOADS="$DOWNLOADS"
      BUNDLE_LOGS="$LOGS"
      BUNDLE_UPDATES="$WORK/updates"
      BUNDLE_PLAYER="$Q1M_WORK"
      BUNDLE_NODATA="The game folder has no id1/pak0.pak yet. Run scripts/q1-metal.zsh use free."
      ;;
    shared)
      local -a dirs
      dirs=("${(@f)$(env -u QOM_ROOT -u QL_WORK -u QL_LOGS -u QL_DOWNLOADS QOM_SHARED=1 HOME='${HOME}' zsh -fc 'source "$1"; print -rl -- "$WORK" "$DOWNLOADS" "$LOGS" "$GAMES_DIR/quake-metal"' platform "$([[ -f "$Q1M_HERE/platform.zsh" ]] && print -r -- "$Q1M_HERE/platform.zsh" || print -r -- "$SHARED/scripts/platform.zsh")")}")
      [[ $#dirs == 4 && -z "${(M)dirs:#^\$\{HOME\}/*}" ]] || die "scripts/platform.zsh did not report shared folders"
      BUNDLE_ROOT="$dirs[1]"
      BUNDLE_DOWNLOADS="$dirs[2]"
      BUNDLE_LOGS="$dirs[3]"
      BUNDLE_UPDATES="${dirs[2]:h}/updates"
      BUNDLE_PLAYER="$dirs[4]"
      BUNDLE_NODATA="Quake has no game data yet."
      ;;
    *) die "Q1M_BUNDLE is checkout, shared, pack or app" ;;
  esac
}

build_firststart() {
  local b="$ROOT/app/build.zsh"
  [[ "$UNAME_S" == Darwin && -f "$b" ]] || return 0
  (( ! ${+Q1M_FIRSTSTART} )) || return 0
  ! firststart_fresh || return 0
  no_game
  say "building first-start window (app)"
  zsh "$b" >"$LOGS/q1-metal-build-firststart.log" 2>&1 ||
    { tail -20 "$LOGS/q1-metal-build-firststart.log" >&2; die "first-start window failed to build: $LOGS/q1-metal-build-firststart.log (Q1M_FIRSTSTART=0 builds without it)"; }
}

firststart_fresh() {
  local built="$ROOT/app/.build" input
  local sparkle="${Q1N_SPARKLE:-${FIRSTSTART_SPARKLE:-$SHARED/.cache/sparkle-$SPARKLE_VERSION}}"
  [[ -x "$built/FirstStart" && "$(cat "$built/flavor" 2>/dev/null)" == "${Q1N_SWIFT6:-0} $sparkle" ]] || return 1
  for input in "$ROOT"/app/*.(swift|zsh)(N) "$ROOT"/app/Resources/**/*(N.) "$SHARED"/kit/**/*(N.) \
    "$SHARED"/applauncher/{applauncher_handover.h,LICENSE}(N) "$SHARED/scripts/sparkle.zsh" \
    "$Q1M_SRC/LICENSE"(N) "$Q1M_WORK/sdl2/src/LICENSE.txt"(N) "$sparkle/LICENSE"; do
    [[ "$built/flavor" -nt "$input" ]] || return 1
  done
}

firststart_dir() {
  local d
  if (( ${+Q1M_FIRSTSTART} )); then
    d="$Q1M_FIRSTSTART"
  else
    d="$ROOT/app/.build"
  fi
  [[ -n "$d" && "$d" != 0 && -x "$d/FirstStart" ]] && print -r -- "$d"
}

put_firststart() {
  local app="${1:-$Q1M_APP}" from f
  local bin="$app/Contents/MacOS" res="$app/Contents/Resources"
  from=$(firststart_dir) || {
    if [[ -d "$app" ]]; then
      rm -rf "$bin/FirstStart" "$app/Contents/Frameworks" "$res/Fonts" "$res/Art" "$res/scripts" "$res/first-start.conf"
    fi
    return 1
  }
  rm -rf "$bin/FirstStart" "$app/Contents/Frameworks" "$res/Fonts" "$res/Art" "$res/scripts" "$res/first-start.conf"
  mkdir -p "$bin" "$res/Fonts" "$res/Art" "$res/scripts"
  cp -f "$from/FirstStart" "$bin/FirstStart" || die "FirstStart does not copy from $from"
  for f in "$from"/Resources/Fonts/*(N.); do cp -f "$f" "$res/Fonts/"; done
  for f in q1-background.jpg q1-logo.png; do
    [[ ! -f "$from/Resources/Art/$f" ]] || cp -f "$from/Resources/Art/$f" "$res/Art/$f"
  done
  for f in q1-metal.zsh q1-nquake.list; do
    cp -p "$Q1M_HERE/$f" "$res/scripts/$f" || die "scripts/$f does not copy into bundle"
  done
  local csrc="$Q1M_HERE/common.zsh"; [[ -f "$csrc" ]] || csrc="$SHARED/scripts/common.zsh"
  cp -p "$csrc" "$res/scripts/common.zsh" || die "scripts/common.zsh does not copy into bundle"
  print -rl -- "game=quake-metal" "script=scripts/q1-metal.zsh" >"$res/first-start.conf"
}

check_sign_prereqs() {
  if [[ "$Q1M_SIGN_IDENTITY" != "-" && ! -f "$Q1M_ENTITLEMENTS" ]]; then
    die "Developer ID signing requires entitlements file (Q1M_ENTITLEMENTS=$Q1M_ENTITLEMENTS)"
  fi
}

sign_item() {
  local target=$1
  local -a args=(--force --sign "$Q1M_SIGN_IDENTITY")
  if [[ "$Q1M_SIGN_IDENTITY" != "-" ]]; then
    check_sign_prereqs
    args+=(--options runtime --timestamp --entitlements "$Q1M_ENTITLEMENTS")
  fi
  codesign "${args[@]}" "$target"
}

SPARKLE_LICENSE=""
put_sparkle() {
  local app="$1" fw="$1/Contents/Frameworks/Sparkle.framework" win="$1/Contents/MacOS/FirstStart" dir from="" f
  rm -rf "$app/Contents/Frameworks"
  [[ -f "$win" ]] || return 0
  [[ -n "$(otool -L "$win" 2>/dev/null | grep 'Sparkle.framework' || true)" || -n "${Q1M_FEED_URL:-}" ]] || return 0
  if [[ -n "${Q1M_SPARKLE:-}" ]]; then
    from="$Q1M_SPARKLE/Sparkle.framework"
    SPARKLE_LICENSE="$Q1M_SPARKLE/LICENSE"
  elif dir=$(firststart_dir) && [[ -d "$dir/Frameworks/Sparkle.framework" ]]; then
    from="$dir/Frameworks/Sparkle.framework"
    SPARKLE_LICENSE=("$SHARED"/.cache/sparkle-*/LICENSE(N[1]))
  elif [[ -f "$SHARED/scripts/sparkle.zsh" ]]; then
    source "$SHARED/scripts/sparkle.zsh"
    local cache="$Q1M_WORK/cache"
    [[ ! -d "$ROOT/app" ]] || cache="$SHARED/.cache"
    dir=$(sparkle_dir "$cache") || die "Sparkle is not available"
    from="$dir/Sparkle.framework"
    SPARKLE_LICENSE="$dir/LICENSE"
  fi
  [[ -d "$from" ]] || die "Sparkle.framework not found (Q1M_SPARKLE, FirstStart build, or scripts/release/sparkle.zsh)"
  mkdir -p "$app/Contents/Frameworks"
  ditto "$from" "$fw" || die "Sparkle.framework does not copy"
  rm -rf "$fw/XPCServices" "$fw/Versions/B/XPCServices"
  for f in "$fw/Versions/B/Sparkle" "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app/Contents/MacOS/Updater"; do
    if [[ -f "$f" && "$(lipo -archs "$f" 2>/dev/null)" != "arm64" ]]; then
      lipo -thin arm64 "$f" -output "$f.arm64" || die "lipo -thin arm64 failed on $f"
      mv -f "$f.arm64" "$f"
    fi
  done
  [[ -n "$(otool -l "$win" | grep '@executable_path/../Frameworks' || true)" ]] ||
    install_name_tool -add_rpath @executable_path/../Frameworks "$win" || die "FirstStart failed to accept Frameworks rpath"
  check_sign_prereqs
  for f in "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" "$fw"; do
    sign_item "$f" >/dev/null 2>&1 || die "$f does not sign"
  done
}

put_icon() {
  local doc="$ROOT/release/AppIcon.icon"
  [[ -f "$doc/icon.json" ]] || return 0
  mkdir -p "$LOGS"
  ! artifact "$1/Contents/Resources" icon make_icon "$doc"/**/*(.) || print yes
}

put_licenses() {
  local app="$1" to="$1/Contents/Resources/Licenses" f port
  rm -rf "$to"
  mkdir -p "$to"
  [[ ! -f "$Q1M_SRC/LICENSE" ]] || cp -f "$Q1M_SRC/LICENSE" "$to/ezQuake-GPL-2.0.txt"
  [[ ! -f "$SHARED/applauncher/LICENSE" ]] || cp -f "$SHARED/applauncher/LICENSE" "$to/applauncher-LGPL-2.1.txt"
  [[ ! -f "$Q1M_SDL/LICENSE.txt" ]] || cp -f "$Q1M_SDL/LICENSE.txt" "$to/SDL2-zlib.txt"
  local installed="$Q1M_BUILD/q1m-vcpkg"
  [[ -d "$installed" ]] || installed="$Q1M_BUILD/vcpkg_installed"
  for f in "$installed"/*/share/*/copyright(N); do
    port="${f:h:t}"
    [[ "$port" == vcpkg-* ]] || cp -f "$f" "$to/$port-copyright.txt"
  done
  (( Q1M_PACK )) || cp -f "$Q1M_IW_BUILD"/licenses/*.txt "$to/"
  [[ ! -d "$app/Contents/Resources/Fonts" || ! -f "$SHARED/kit/Resources/Fonts/BarlowCondensed-OFL.txt" ]] ||
    cp -f "$SHARED/kit/Resources/Fonts/BarlowCondensed-OFL.txt" "$to/BarlowCondensed-OFL.txt"
  [[ ! -f "$app/Contents/MacOS/FirstStart" || ! -f "$SHARED/kit/LICENSE" ]] ||
    cp -f "$SHARED/kit/LICENSE" "$to/launcher-kit-MIT.txt"
  [[ -z "${SPARKLE_LICENSE:-}" || ! -f "$SPARKLE_LICENSE" ]] || cp -f "$SPARKLE_LICENSE" "$to/Sparkle-LICENSE.txt"
  {
    print -r -- "What is in this app, and under which licence."
    print -r -- "Source code, with how to build and relink it: https://github.com/jdrly/onmac-io (LICENSING.md), at the commit in VERSION."
    print -r -- ""
    print -r -- "ezQuake $EZQUAKE_VERSION ($EZQUAKE_COMMIT) with q1mtl (native Metal renderer): GNU GPL, version 2 or later. ezQuake-GPL-2.0.txt"
    print -r -- "NVIDIA FXAA 3.11 (q1mtl/shaders/fxaa.metal): 3-clause BSD license."
    print -r -- "SDL $SDL2_VERSION (static, -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON): zlib license. SDL2-zlib.txt"
    for f in "$to"/*-copyright.txt(N); do
      print -r -- "${${f:t}%-copyright.txt}: ${f:t}"
    done
    if (( ! Q1M_PACK )); then
      print -r -- "Ironwail with iwmtl (native Metal renderer): GNU GPL, version 2 or later. Ironwail-GPL-2.0.txt"
      print -r -- "Libraries and code inside Ironwail:"
      for f in "$Q1M_IW_BUILD"/licenses/*.txt; do
        [[ "${f:t}" == Ironwail-GPL-2.0.txt ]] || print -r -- "  ${f:t}"
      done
    fi
    [[ ! -f "$to/applauncher-LGPL-2.1.txt" ]] || print -r -- "applauncher: GNU LGPL, version 2.1. applauncher-LGPL-2.1.txt"
    [[ ! -f "$to/launcher-kit-MIT.txt" ]] || print -r -- "Shared SwiftUI launcher kit: MIT License. launcher-kit-MIT.txt"
    [[ ! -f "$to/BarlowCondensed-OFL.txt" ]] || print -r -- "Barlow Condensed: SIL Open Font License 1.1. BarlowCondensed-OFL.txt"
    [[ ! -f "$to/Sparkle-LICENSE.txt" ]] || print -r -- "Sparkle: Sparkle-LICENSE.txt"
  } >"$to/README.txt"
}

emit_qw_conf() {
  local fps="${Q1M_FPS:-308}"
  print -r -- "run $Q1M_EXE_NAME"
  print -r -- 'env Q1M_GAME=${QOM_GAME_DIR}/game'
  if [[ "${Q1M_SPACE:-1}" != "0" ]]; then
    print -r -- "env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
  fi
  print -r -- "env Q1M_PRESENT=async"
  print -r -- "env Q1M_ONE_ON_ITS_WAY=1"
  print -r -- 'env Q1M_METALLIB=${APPLAUNCHER_FOLDER}/../Resources/q1mtl.metallib'
  print -r -- 'home ${QOM_GAME_DIR}/home'
  print -r -- 'log ${QOM_LOGS}/q1-metal.log'
  print -r -- "need \${Q1M_GAME}/id1/pak0.pak|$BUNDLE_NODATA"
  print -r -- "arg -basedir"
  print -r -- 'arg ${Q1M_GAME}'
  if [[ -n "${Q1M_WINDOW:-}" ]]; then
    print -rl -- \
      "arg-unless Q1M_VIDEO +set" "arg-unless Q1M_VIDEO vid_fullscreen" "arg-unless Q1M_VIDEO 0" \
      "arg-unless Q1M_VIDEO +set" "arg-unless Q1M_VIDEO vid_win_width" "arg-unless Q1M_VIDEO ${Q1M_WINDOW%x*}" \
      "arg-unless Q1M_VIDEO +set" "arg-unless Q1M_VIDEO vid_win_height" "arg-unless Q1M_VIDEO ${Q1M_WINDOW#*x}"
  else
    print -rl -- \
      "arg-unless Q1M_VIDEO +set" "arg-unless Q1M_VIDEO vid_fullscreen" "arg-unless Q1M_VIDEO 1" \
      "arg-unless Q1M_VIDEO +set" "arg-unless Q1M_VIDEO vid_usedesktopres" "arg-unless Q1M_VIDEO 1"
  fi
  print -r -- "args-env Q1M_VIDEO"
  print -rl -- \
    "arg-unless Q1M_FPS_IN_ARGS +cl_maxfps" \
    "arg-unless Q1M_FPS_IN_ARGS \${Q1M_FPS:-$fps}"
  print -r -- "args-env Q1M_LAUNCH_ARGS"
  print -rl -- "arg +set" "arg vid_hwgammacontrol" "arg 0"
  print -r -- "arg-alone +menu_main"
}

emit_sp_conf() {
  print -r -- "run ../Helpers/q1-sp"
  print -r -- 'need ${QOM_GAME_DIR}/sp/data|Quake single player has no game data yet.'
  print -r -- 'home ${QOM_GAME_DIR}/sp/home'
  print -r -- 'log ${QOM_LOGS}/q1-metal-sp.log'
  if [[ "${Q1M_SPACE:-1}" != "0" ]]; then
    print -r -- "env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
  else
    print -r -- "env SDL_VIDEO_MAC_FULLSCREEN_SPACES=0"
  fi
  print -rl -- "arg run" 'arg ${QOM_GAME_DIR}/sp' 'arg ${Q1M_SP_FLAVOR}' 'arg ${Q1M_SP_GAME}' 'arg ${APPLAUNCHER_FOLDER}/ironwail'
  if [[ -n "${Q1M_WINDOW:-}" ]]; then
    print -rl -- "arg -window" "arg -width" "arg ${Q1M_WINDOW%x*}" "arg -height" "arg ${Q1M_WINDOW#*x}"
  else
    print -r -- "arg -fullscreen"
  fi
}

emit_launcher_conf() {
  local window="$1" updates="$2" profile="${3:-}"
  print -r -- "# Written by scripts/q1-metal.zsh (bundle-conf) for ../shared/applauncher/applauncher.c"
  if [[ -n "$profile" ]]; then
    emit_${profile}_conf
    if (( window && updates )); then
      print -r -- "before \${APPLAUNCHER_FOLDER}/../Resources/scripts/q1-metal.zsh|daily-check|$BUNDLE_UPDATES/quake-metal.checked|\${APPLAUNCHER_FOLDER}/FirstStart"
    fi
    return 0
  fi
  (( Q1M_PACK )) || print -rl -- "profile qw" "profile sp"
  print -r -- "env QOM_GAME_DIR=\${Q1M_DIR:-$BUNDLE_PLAYER}"
  print -r -- "env QOM_LOGS=$BUNDLE_LOGS"
  if (( Q1M_PACK )); then
    emit_qw_conf
    return 0
  fi
  if (( window )); then
    print -r -- "env QL_WORK=$BUNDLE_ROOT"
    print -r -- "env QL_DOWNLOADS=$BUNDLE_DOWNLOADS"
    print -r -- 'env Q1M_APP=${APPLAUNCHER_FOLDER}/../..'
    print -r -- "window FirstStart"
    print -r -- "env APPLAUNCHER_WINDOW=1"
    print -r -- 'log ${QOM_LOGS}/q1-metal.log'
    if (( updates )); then
      print -r -- "env QOM_UPDATE_AVAILABLE=$BUNDLE_UPDATES/quake-metal.available"
      print -r -- 'window-if ${QOM_UPDATE_AVAILABLE}'
      print -r -- "daily $BUNDLE_UPDATES/quake-metal.checked|FirstStart --check-updates"
    fi
  fi
}

write_bundle() {
  local app="${1:-$Q1M_APP}" window=0 updates=0 icon=ezquake.icns iconname=""
  [[ "$Q1M_BUNDLE_ID" != cz.jandrly.quakeonmac && "$Q1M_BUNDLE_ID" != cz.jandrly.quakeonmac.* ]] ||
    die "Q1M_BUNDLE_ID collides with glmt Quake bundle: $Q1M_BUNDLE_ID"
  [[ "${Q1M_FPS:-308}" == <-> ]] || die "Q1M_FPS must be a non-negative integer: '$Q1M_FPS'"
  [[ -z "${Q1M_WINDOW:-}" || "$Q1M_WINDOW" == <->x<-> ]] || die "Q1M_WINDOW must be WIDTHxHEIGHT: '$Q1M_WINDOW'"
  if [[ -n "${Q1M_FEED_URL:-}" ]]; then
    firststart_dir >/dev/null || die "Q1M_FEED_URL needs a first-start window (Q1M_FIRSTSTART)"
    [[ "${Q1M_ED_PUBLIC_KEY:-}" == [A-Za-z0-9+/=]## ]] || die "Q1M_FEED_URL needs Q1M_ED_PUBLIC_KEY (Sparkle public key)"
    [[ "$Q1M_FEED_URL" == https://[A-Za-z0-9._~/-]## ]] || die "Q1M_FEED_URL is not an https address: $Q1M_FEED_URL"
  fi
  bundle_defaults
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  rm -rf "$app/Contents/Helpers" "$app"/Contents/Resources/launcher-*.conf(N)
  ! put_firststart "$app" || window=1
  (( Q1M_PACK )) || artifact "$app/Contents/Helpers" q1-sp make_sp "$ROOT"/tools/q1-sp*.(c|h)

  local minimum=15.0

  if [[ "$UNAME_S" == Darwin ]]; then
    if [[ "$(put_icon "$app")" == yes ]]; then
      icon=AppIcon
      iconname="  <key>CFBundleIconName</key><string>AppIcon</string>"$'\n'
    elif [[ -f "$Q1M_SRC/dist/macOS/ezquake.icns" ]]; then
      cp -f "$Q1M_SRC/dist/macOS/ezquake.icns" "$app/Contents/Resources/ezquake.icns"
    fi
  elif [[ -f "$Q1M_SRC/dist/macOS/ezquake.icns" ]]; then
    cp -f "$Q1M_SRC/dist/macOS/ezquake.icns" "$app/Contents/Resources/ezquake.icns"
  fi

  local short="$EZQUAKE_VERSION" number="$EZQUAKE_VERSION" more=""
  if (( Q1M_RELEASE )); then
    short="$Q1M_APP_VERSION"
    number="$Q1M_APP_VERSION"
    more+="  <key>CFBundleDevelopmentRegion</key><string>en</string>"$'\n'
    more+="  <key>LSArchitecturePriority</key><array><string>arm64</string></array>"$'\n'
    more+="  <key>NSHumanReadableCopyright</key><string>Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC. Built from ezQuake and Ironwail (GPL-2.0) with q1mtl and iwmtl.</string>"$'\n'
  fi

  local has_sparkle_link=0
  if (( window )) && [[ "$UNAME_S" == Darwin ]] && [[ -n "$(otool -L "$app/Contents/MacOS/FirstStart" 2>/dev/null | grep 'Sparkle.framework' || true)" ]]; then
    has_sparkle_link=1
  fi

  if [[ -n "${Q1M_FEED_URL:-}" ]]; then
    updates=1
    more+="  <key>SUFeedURL</key><string>$Q1M_FEED_URL</string>"$'\n'
    more+="  <key>SUPublicEDKey</key><string>$Q1M_ED_PUBLIC_KEY</string>"$'\n'
    more+="  <key>SUEnableAutomaticChecks</key><false/>"$'\n'
    more+="  <key>SUVerifyUpdateBeforeExtraction</key><true/>"$'\n'
    more+="  <key>SUAllowsAutomaticUpdates</key><false/>"$'\n'
    more+="  <key>SUAutomaticallyUpdate</key><false/>"$'\n'
  elif (( has_sparkle_link )); then
    more+="  <key>SUEnableAutomaticChecks</key><false/>"$'\n'
    more+="  <key>SUAllowsAutomaticUpdates</key><false/>"$'\n'
    more+="  <key>SUAutomaticallyUpdate</key><false/>"$'\n'
  fi

  cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$Q1M_BUNDLE_NAME</string>
  <key>CFBundleDisplayName</key><string>$Q1M_BUNDLE_NAME</string>
  <key>CFBundleIdentifier</key><string>$Q1M_BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>launch</string>
  <key>CFBundleIconFile</key><string>$icon</string>
${iconname}  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$short</string>
  <key>CFBundleVersion</key><string>$number</string>
  <key>LSMinimumSystemVersion</key><string>$minimum</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.action-games</string>
  <key>LSSupportsGameMode</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDesktopFolderUsageDescription</key><string>Collect Logs saves its zip file to your Desktop.</string>
$more</dict>
</plist>
PLIST

  if [[ "$UNAME_S" == Darwin ]]; then
    plutil -lint -s "$app/Contents/Info.plist" || die "$app/Contents/Info.plist is not a valid property list"
  fi
  printf 'APPL????' >"$app/Contents/PkgInfo"

  artifact "$app/Contents/MacOS" launch make_launch "$SHARED"/applauncher/applauncher*.(c|h)

  emit_launcher_conf "$window" "$updates" >"$app/Contents/Resources/launcher.conf"
  (( ! Q1M_PACK )) || return 0
  local profile
  for profile in qw sp; do
    emit_launcher_conf "$window" "$updates" $profile >"$app/Contents/Resources/launcher-$profile.conf"
  done
}

audit_bundle() {
  local app="${1:-$Q1M_APP}" mode="${2:-${Q1M_BUNDLE:-checkout}}" f bad
  local plist="$app/Contents/Info.plist"
  local conf="$app/Contents/Resources/launcher.conf"
  local mlib="$app/Contents/Resources/q1mtl.metallib"
  local ver="$app/Contents/Resources/VERSION"
  local exe="$app/Contents/MacOS/$Q1M_EXE_NAME"
  local launcher="$app/Contents/MacOS/launch"
  local res="$app/Contents/Resources" name
  local -a confs=("$conf") exes=("$exe" "$launcher") mlibs=("$mlib") allowed=(MacOS/{launch,ezquake,FirstStart}) extra

  [[ -d "$app" ]] || die "bundle not found: $app"
  [[ -f "$plist" && -f "$conf" && -f "$ver" && -f "$app/Contents/PkgInfo" ]] || die "bundle missing core metadata in $app"
  [[ -x "$exe" && -x "$launcher" ]] || die "bundle missing ezquake or launch executable in $app/Contents/MacOS"
  if grep -q '^profile ' "$conf"; then
    [[ "$(grep '^profile ' "$conf")" == $'profile qw\nprofile sp' ]] || die "launcher.conf must list the profiles qw and sp: $conf"
    confs+=("$res"/launcher-{qw,sp}.conf)
    exes+=("$app/Contents/MacOS/ironwail" "$app/Contents/Helpers/q1-sp")
    mlibs+=("$res/iwmtl.metallib")
    allowed+=(MacOS/ironwail Helpers/q1-sp)
    [[ "$(<"$ver")" == ezquake\ *$'\n'ironwail\ * ]] || die "VERSION does not name ezquake and then ironwail: $ver"
    local -a notices=(${(f)"$(sed -n '/^### Quake: Ironwail$/,/^## /s/^|.*| `\(.*\.txt\)` |$/\1/p' "${ROOT:h:h}/LICENSING.md")"})
    (( $#notices )) || die "LICENSING.md lists no Ironwail notices"
    for name in $notices; do
      [[ -s "$res/Licenses/$name" ]] || die "bundle missing Ironwail notice $name"
    done
  else
    extra=("$res"/launcher-*.conf(N) "$res"/iwmtl.metallib(N) "$res"/Licenses/Ironwail-*(N))
    (( ! $#extra )) || die "bundle without profiles carries ${extra[1]#$app/}"
  fi
  for f in $confs; do [[ -s "$f" ]] || die "bundle missing ${f#$app/}"; done
  for f in $exes; do [[ -x "$f" ]] || die "bundle missing executable ${f#$app/}"; done
  for f in $mlibs; do
    [[ -f "$f" && "$(LC_ALL=C head -c 4 "$f")" == "MTLB" ]] || die "bundle missing valid ${f:t} (MTLB header): $f"
  done
  for f in "$app"/Contents/{MacOS,Helpers,Frameworks}/*(DN); do
    name="${f#$app/Contents/}"
    [[ "$name" == Frameworks/Sparkle.framework ]] || (( ${allowed[(Ie)$name]} )) || die "bundle has unexpected code: $name"
  done
  extra=("$app"/**/*.(#i)(pak|pk3|kpf|wad|bsp|mdl|md3|md5mesh|md5anim|spr|lmp|dem|sav|ogg|wav)(DN))
  (( ! $#extra )) || die "bundle has game data: ${extra[1]#$app/}"
  [[ -f "$app/Contents/Resources/ezquake.icns" || -f "$app/Contents/Resources/AppIcon.icns" ]] || die "bundle missing icon in $app/Contents/Resources"

  local bid
  bid=$(sed -n 's|.*<key>CFBundleIdentifier</key><string>\([^<]*\)</string>.*|\1|p' "$plist")
  [[ -n "$bid" && "$bid" != cz.jandrly.quakeonmac && "$bid" != cz.jandrly.quakeonmac.* ]] ||
    die "bundle identifier missing or collides with glmt Quake bundle: '$bid'"
  grep -q '<key>LSSupportsGameMode</key><true/>' "$plist" || die "LSSupportsGameMode missing in $plist"
  grep -q '<key>NSHighResolutionCapable</key><true/>' "$plist" || die "NSHighResolutionCapable missing in $plist"
  ! grep -qE 'GLMT_|libglmt|opengl' $confs || die "launcher configs contain forbidden GL/glmt references in $res"
  for f in $exes; do
    bad=$(nm "$f") || die "nm failed on ${f:t}"
    bad=$(print -r -- "$bad" | grep -E '(^| )_?(gl[A-Z]|GL_[A-Z]|GLM_|GLC_|CGL|NSOpenGL|vk[A-Z]|VK_|glmt)| U _?SDL_(GL|Vulkan)_|newLibraryWithSource' | grep -vE ' _?glConfig$' || true)
    [[ -z "$bad" ]] || die "${f:t} has forbidden symbols:
$bad"
  done

  if [[ "$UNAME_S" == Darwin ]]; then
    plutil -lint -s "$plist" || die "Info.plist failed plutil lint: $plist"
    local -a execs=($exes "$app"/Contents/MacOS/FirstStart(N))
    local sf
    for sf in \
      "$app/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle" \
      "$app/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate" \
      "$app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app/Contents/MacOS/Updater"; do
      [[ ! -f "$sf" ]] || execs+=("$sf")
    done
    for f in "${execs[@]}"; do
      [[ "$(lipo -archs "$f")" == "arm64" ]] || die "${f:t} arch is not arm64: $(lipo -archs "$f")"
      bad=$(otool -L "$f" | grep -E 'OpenGL(ES)?\.framework|/libGL[^a-z]|/libEGL|/libGLES|MoltenVK|libvulkan|libglmt' || true)
      [[ -z "$bad" ]] || die "${f:t} links forbidden OpenGL/Vulkan/MoltenVK/glmt library:
$bad"
    done
    for f in ${exes:#*/(launch|q1-sp)}; do
      bad=$(otool -L "$f")
      [[ "$bad" == *"Metal.framework"* && "$bad" == *"QuartzCore.framework"* ]] || die "bundled ${f:t} does not link Metal.framework and QuartzCore.framework"
    done
    for f in $exes; do
      bad=$(otool -L "$f" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)' || true)
      [[ -z "$bad" ]] || die "${f:t} links non-system library:
$bad"
      bad=$(otool -l "$f" | awk '$1 == "path" && $2 !~ /^@/ { print $2 }')
      [[ -z "$bad" ]] || die "${f:t} has an rpath outside the bundle: $bad"
    done
    if [[ -f "$app/Contents/MacOS/FirstStart" ]]; then
      bad=$(otool -L "$app/Contents/MacOS/FirstStart" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/|@rpath/Sparkle\.framework/)' || true)
      [[ -z "$bad" ]] || die "FirstStart links unexpected library:
$bad"
    fi
    for f in "$app"/Contents/Helpers/*(N); do
      [[ "$(otool -l "$f" | awk '$1 == "minos" { print $2 }')" == "$MACOSX_DEPLOYMENT_TARGET" ]] || die "${f:t} minos is not $MACOSX_DEPLOYMENT_TARGET"
    done
    for f in $exes "$app"/Contents/MacOS/FirstStart(N); do
      bad=$(codesign -d --entitlements - --xml "$f" 2>/dev/null) || die "${f:t} is not signed"
      [[ "$bad" != *"<key>"* ]] || die "${f:t} has entitlements: $bad"
    done
    check_macos_target "$app"
    codesign --verify --deep --strict "$app" >/dev/null 2>&1 || die "codesign --verify --deep --strict failed on $app"
  fi

  if [[ "$mode" != shared ]] && grep -qF 'env QOM_GAME_DIR=${Q1M_DIR:-${HOME}/' "$conf"; then
    mode=shared
  fi

  local -a host_patterns=("/home/runner" "$ROOT/" "$Q1M_WORK/")
  [[ -z "${HOME:-}" ]] || host_patterns+=("$HOME/")
  [[ -z "${GITHUB_WORKSPACE:-}" ]] || host_patterns+=("$GITHUB_WORKSPACE")
  local -a host_grep=() all_grep=(-e "/Users/")
  local pat
  for pat in "${host_patterns[@]}"; do
    host_grep+=(-e "$pat")
    all_grep+=(-e "$pat")
  done

  local -a bin_files=("$app"/Contents/{MacOS,Helpers}/*(.N) $mlibs "$plist" "$ver")
  local hits="" n u_hits
  for f in "${bin_files[@]}"; do
    if [[ "${f:t}" == "FirstStart" ]]; then
      n=$(LC_ALL=C grep -a -c -F "${host_grep[@]}" "$f" || true)
      u_hits=$(LC_ALL=C grep -a -oE '/Users/[A-Za-z0-9._-]+/' "$f" | grep -vxF '/Users/you/' | wc -l | tr -d ' ' || true)
      (( n + u_hits == 0 )) || hits+="${f#$app/}: $((n + u_hits)) leaked build-host path lines"$'\n'
    else
      n=$(LC_ALL=C grep -a -c -F "${all_grep[@]}" "$f" || true)
      (( n == 0 )) || hits+="${f#$app/}: $n leaked build-host path lines"$'\n'
    fi
  done
  if [[ "$mode" == shared ]]; then
    local -a cfg_files=($confs "$app/Contents/Resources/first-start.conf"(N))
    for f in "${cfg_files[@]}"; do
      n=$(LC_ALL=C grep -a -c -F "${all_grep[@]}" "$f" || true)
      (( n == 0 )) || hits+="${f#$app/}: $n leaked build-host path lines"$'\n'
    done
  fi
  [[ -z "$hits" ]] || die "build-host path leakage detected in $app:
$hits"
  say "bundle audit passed ($app, id=$bid, mode=$mode)"
}

bundle_stamp() {
  local swift="$ROOT/app" from="${Q1M_FIRSTSTART:-$ROOT/app/.build}"
  local sparkle="${Q1N_SPARKLE:-${FIRSTSTART_SPARKLE:-$SHARED/.cache/sparkle-$SPARKLE_VERSION}}"
  local -a inputs=(
    "$SHARED"/scripts/{common,platform,sparkle}.zsh "$Q1M_HERE/q1-metal.zsh" "$Q1M_HERE/q1-nquake.list"
    "$ROOT"/tools/q1-sp*.(c|h)
    "$SHARED"/applauncher/applauncher*.(c|h) "$SHARED"/applauncher/LICENSE(N.)
    "$swift"/*.swift(.) "$swift"/build.zsh(.)
    "$swift"/Resources/Art/q1-background.jpg(N.) "$swift"/Resources/Art/q1-logo.png(N.)
    "$SHARED"/kit/**/*(.) "$ROOT"/release/AppIcon.icon/**/*(N.)
    "$Q1M_ENTITLEMENTS"(N.)
    "$Q1M_SRC"/{LICENSE,dist/macOS/ezquake.icns}(N.) "$Q1M_SDL"/LICENSE.txt(N.)
    "$Q1M_BUILD"/q1m-vcpkg/*/share/*/copyright(N.) "$Q1M_IW_BUILD"/licenses/*(N.)
    "$sparkle"/Sparkle.framework/**/*(N.) "$sparkle"/LICENSE(N.)
    "$from"/Frameworks/Sparkle.framework/**/*(N.)
  )
  [[ -z "${Q1M_SPARKLE:-}" ]] || inputs+=("$Q1M_SPARKLE"/Sparkle.framework/**/*(N.) "$Q1M_SPARKLE"/LICENSE(N.))
  [[ -z "${Q1M_FIRSTSTART:-}" ]] || inputs+=("$from"/FirstStart(N.) "$from"/Resources/**/*(N.))
  bundle_defaults
  {
    print -rl -- "${Q1M_BUNDLE:-checkout}" "$Q1M_PACK" "$Q1M_RELEASE" "${Q1M_APP_VERSION:-}" \
      "$Q1M_BUNDLE_ID" "$Q1M_BUNDLE_NAME" "$Q1M_SIGN_IDENTITY" "${Q1M_FEED_URL:-}" "${Q1M_ED_PUBLIC_KEY:-}" \
      "${Q1N_SWIFT6:-0}" "${Q1M_FIRSTSTART-unset}" "${Q1M_SPARKLE:-}" "$sparkle"
    emit_launcher_conf 1 1
    emit_launcher_conf 1 1 qw
    emit_launcher_conf 1 1 sp
    "${SHA256[@]}" "${inputs[@]}"
  } | "${SHA256[@]}" | cut -d' ' -f1
}

stage_engine() {
  local app="$1" lib="$1/Contents/Resources/${3:t}" exe="$1/Contents/MacOS/${2:t}" rp
  cp -f "$2" "$exe"
  cp -f "$3" "$lib"
  [[ "$(LC_ALL=C head -c 4 "$lib")" == "MTLB" ]] || die "staged ${3:t} lacks MTLB header"
  for rp in ${(f)"$(otool -l "$exe" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')"}; do
    [[ "$rp" == @* ]] || install_name_tool -delete_rpath "$rp" "$exe" || die "failed to remove rpath $rp from ${exe:t}"
  done
  strip -S "$exe" >/dev/null 2>&1 || die "strip failed on ${exe:t}"
  sign_item "$exe" >/dev/null 2>&1 || die "codesign failed on ${exe:t}"
}

cmd_install() {
  [[ $# == 0 || ( $# == 1 && "$1" == --fast ) ]] || die "usage: scripts/q1-metal.zsh install [--fast]"
  mac_only
  need_built
  (( Q1M_PACK )) || need_ironwail
  acquire_lock
  no_game
  q1m_running && die "ezQuake (metal) runs from $Q1M_APP: scripts/q1-metal.zsh stop first"
  check_sign_prereqs
  mkdir -p "${Q1M_APP:h}" "$LOGS"
  source "$SHARED/scripts/sparkle.zsh"
  local fast=0 stamp="$Q1M_APP/Contents/Resources/q1m-template.sha256" expected
  local tmp
  STAGE_DIR=$(mktemp -d "${Q1M_APP:h}/.q1m.XXXXXXXX")
  tmp="$STAGE_DIR/${Q1M_APP:t}"
  if [[ "${1:-}" == --fast && -f "$stamp" && "$Q1M_SIGN_IDENTITY" == "-" ]]; then
    expected=$(bundle_stamp)
    if [[ "$(<"$stamp")" == "$expected" ]] && codesign --verify --deep --strict "$Q1M_APP" 2>/dev/null; then
      fast=1
      say "fast restage"
      copy_tree_ro "$Q1M_APP" "$tmp"
    fi
  fi
  if (( ! fast )); then
    build_firststart
    write_bundle "$tmp"
  fi

  stage_engine "$tmp" "$Q1M_BIN/$Q1M_EXE_NAME" "$Q1M_BIN/q1mtl.metallib"
  (( Q1M_PACK )) || stage_engine "$tmp" "$Q1M_IW_BUILD/ironwail" "$Q1M_IW_BUILD/iwmtl.metallib"
  if [[ ! -f "$tmp/Contents/Resources/ezquake.icns" && ! -f "$tmp/Contents/Resources/AppIcon.icns" ]]; then
    rm -rf "$tmp"
    die "ezquake.icns missing at $Q1M_SRC/dist/macOS/ezquake.icns"
  fi

  if (( ! fast )); then
    sign_item "$tmp/Contents/MacOS/launch" >/dev/null 2>&1 || die "codesign failed on launch"
    (( Q1M_PACK )) || sign_item "$tmp/Contents/Helpers/q1-sp" >/dev/null 2>&1 || die "codesign failed on q1-sp"

    if [[ -f "$tmp/Contents/MacOS/FirstStart" ]]; then
      strip -x "$tmp/Contents/MacOS/FirstStart" >/dev/null 2>&1 || die "strip failed on FirstStart"
      put_sparkle "$tmp"
      sign_item "$tmp/Contents/MacOS/FirstStart" >/dev/null 2>&1 || die "codesign failed on FirstStart"
    else
      say "no first-start window in this bundle (Q1M_FIRSTSTART names a built FirstStart folder)"
    fi

    put_licenses "$tmp"
    bundle_stamp >"$tmp/Contents/Resources/${stamp:t}"
  fi

  local commit
  commit=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || print unknown)
  [[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ]] || commit="$commit with changes"
  {
    print -r -- "ezquake $EZQUAKE_VERSION (${EZQUAKE_COMMIT[1,8]}), SDL2 $SDL2_VERSION, q1mtl $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown), built $(date '+%F %T') ($Q1M_PLATFORM-$Q1M_ARCH)"
    (( Q1M_PACK )) || cat "$Q1M_IW_BUILD/VERSION"
    print -r -- "commit $commit"
    (( ! Q1M_RELEASE )) || print -r -- "app $Q1M_APP_VERSION"
    [[ ! -d "$tmp/Contents/Frameworks/Sparkle.framework" ]] || print -r -- "sparkle ${SPARKLE_VERSION:-bundled}"
  } >"$tmp/Contents/Resources/VERSION"

  if (( Q1M_RELEASE )); then
    [[ -f "$tmp/Contents/MacOS/FirstStart" ]] || { rm -rf "$tmp"; die "standalone app requires FirstStart (Q1M_FIRSTSTART)"; }
    [[ -z "${Q1M_FEED_URL:-}" || -d "$tmp/Contents/Frameworks/Sparkle.framework" ]] || { rm -rf "$tmp"; die "Q1M_FEED_URL set without Sparkle.framework"; }
  fi

  sign_item "$tmp" >"$LOGS/q1-metal-codesign.log" 2>&1 || { cat "$LOGS/q1-metal-codesign.log" >&2; rm -rf "$tmp"; die "codesign failed on $tmp"; }
  audit_bundle "$tmp" "${Q1M_BUNDLE:-checkout}" || { rm -rf "$tmp"; exit 1; }

  rm -rf "$Q1M_APP"
  mv "$tmp" "$Q1M_APP"
  local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  touch "$Q1M_APP"
  [[ ! -x "$lsregister" ]] || "$lsregister" -f "$Q1M_APP" >/dev/null 2>&1 || true
  say "installed: $Q1M_APP ($(head -1 "$Q1M_APP/Contents/Resources/VERSION"))"
}

cmd_logs() {
  mkdir -p "$LOGS"
  local -a files=("$LOGS"/q1-metal*.log(N))
  if (( $#files == 0 )); then
    say "no q1-metal logs yet in $LOGS"
    return 0
  fi
  tail -n 40 -f "${files[@]}"
}

need_built() {
  [[ -x "$Q1M_BIN/$Q1M_EXE_NAME" ]] || die "ezQuake metal binary missing at $Q1M_BIN/$Q1M_EXE_NAME (run scripts/q1-metal.zsh build)"
  [[ -x "$Q1M_BIN/mkq1fixture" ]] || die "mkq1fixture missing at $Q1M_BIN/mkq1fixture (run scripts/q1-metal.zsh build)"
  [[ -x "$Q1M_BIN/pngcheck" ]] || die "pngcheck missing at $Q1M_BIN/pngcheck (run scripts/q1-metal.zsh build)"
  if [[ "$UNAME_S" == Darwin ]]; then
    [[ -f "$Q1M_BIN/q1mtl.metallib" ]] || die "prebuilt q1mtl.metallib missing at $Q1M_BIN/q1mtl.metallib (run scripts/q1-metal.zsh build)"
  fi
}

need_ironwail() {
  local f
  for f in ironwail iwmtl.metallib VERSION licenses/Ironwail-GPL-2.0.txt; do
    [[ -s "$Q1M_IW_BUILD/$f" ]] || die "$f missing at $Q1M_IW_BUILD (run scripts/q1-metal.zsh build)"
  done
}

typeset -a pass_names=() pass_pids=() pass_logs=()
start_pass() {
  local name="$1" log="$2"
  local -a running
  shift 2
  while running=(${(M)${(v)jobstates}:#running*}) && (( $#running >= Q1M_JOBS )); do sleep 0.05; done
  "$@" >"$log" 2>&1 &
  pass_names+=("$name")
  pass_pids+=($!)
  pass_logs+=("$log")
}
finish_passes() {
  local i
  local -a failed=()
  for (( i = 1; i <= $#pass_pids; i++ )); do
    wait $pass_pids[i] || failed+=("$pass_names[i]")
    cat "$pass_logs[i]"
  done
  pass_names=() pass_pids=() pass_logs=()
  (( ! $#failed )) || die "failed passes: $failed"
}

prepare_minimal_fixture() {
  local dir="$1"
  mkdir -p "$dir"
  "$Q1M_BIN/mkq1fixture" "$dir" || die "mkq1fixture failed for $dir"
}

run_offscreen() {
  local timeout_secs="$1" basedir="$2" home_dir="$3" log_file="$4"
  shift 4
  mkdir -p "$home_dir" "${log_file:h}"
  local -a env_cmd=(
    HOME="$home_dir"
    SDL_VIDEODRIVER=dummy
    SDL_AUDIODRIVER=dummy
    Q1M_OFFSCREEN=1
  )
  if [[ "$UNAME_S" == Darwin ]]; then
    env_cmd+=(MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-${Q1M_DEBUG_LAYER:-1}}")
  fi
  env "${env_cmd[@]}" ${Q1M_NICE[@]} python3 -c \
    'import subprocess, sys; sys.exit(subprocess.run(sys.argv[2:], timeout=int(sys.argv[1])).returncode)' \
    "$timeout_secs" "$Q1M_BIN/$Q1M_EXE_NAME" -basedir "$basedir" "$@" \
    >"$log_file" 2>&1 || { tail -60 "$log_file" >&2 || true; die "off-screen ezQuake exited non-zero: $log_file"; }
}

verify_no_metal_validation_errors() {
  local log_file="$1" bad
  bad=$(grep -iE 'q1mtl: command buffer error|MTLCommandBufferStatusError|MTLDebug|Metal API Validation|MTLGPUDebug|AGX.*assert|Failed assertion|validate.*failed' "$log_file" | grep -ivE 'API Validation Enabled|Shader Validation Enabled|Frame Capture Enabled' || true)
  [[ -z "$bad" ]] || die "Metal validation errors in $log_file:
$bad"
}

verify_shot_metrics() {
  local log_file="$1" platform="$2" record_file="${3:-}"
  python3 - "$log_file" "$platform" "$record_file" <<'PY'
import json, re, sys

text = open(sys.argv[1], errors="replace").read()
platform = sys.argv[2]
record_file = sys.argv[3]

if platform == "darwin":
    m = re.search(
        r"q1mtl: shutdown complete mode=full backend=metal alloc_bytes=(\d+) presenter_threads=(\d+) pso_count=(\d+) pso_after_frame1=(\d+) pso_cvar_rebuild=(\d+) ring_slot_bytes=(\d+)",
        text,
    )
    if not m:
        sys.exit("missing macOS shutdown metrics line (pso_count/pso_after_frame1/ring_slot_bytes)")
    alloc_b, threads, pso_cnt, pso_after, pso_reb, ring_b = [int(x) for x in m.groups()]
    if threads != 0:
        sys.exit(f"presenter threads leaked on shutdown: {threads}")
    if pso_cnt <= 0:
        sys.exit(f"expected pso_count > 0, got {pso_cnt}")
    if pso_after != 0:
        sys.exit(f"pso_after_frame1={pso_after} != 0 (PSOs compiled after frame 1)")
    if ring_b > 4 * 1024 * 1024:
        sys.exit(f"ring_slot_bytes={ring_b} exceeds 4 MB/slot budget")
    print(f"metrics OK (macOS): pso_count={pso_cnt} pso_after_frame1={pso_after} pso_cvar_rebuild={pso_reb} ring_slot_bytes={ring_b} (<=4MB/slot) alloc_bytes={alloc_b} presenter_threads={threads}")
else:
    if not record_file:
        sys.exit("missing record_file path for Linux null verification")
    rec = json.load(open(record_file))
    if rec.get("draws", 0) <= 0:
        sys.exit(f"expected draws > 0 in mtl_null record, got {rec}")
    if rec.get("hud_draws", 0) <= 0:
        sys.exit(f"expected hud_draws > 0 in mtl_null record, got {rec}")
    if rec.get("console_draws", 0) <= 0:
        sys.exit(f"expected console_draws > 0 in mtl_null record, got {rec}")
    if rec.get("menu_draws", 0) <= 0:
        sys.exit(f"expected menu_draws > 0 in mtl_null record, got {rec}")
    if rec.get("pso_after_frame1", 1) != 0:
        sys.exit(f"pso_after_frame1 != 0 in mtl_null record: {rec}")
    if rec.get("ring_violations", 1) != 0:
        sys.exit(f"ring_violations != 0 in mtl_null record: {rec}")
    if rec.get("draw_violations", 1) != 0:
        sys.exit(f"draw_violations != 0 in mtl_null record: {rec}")
    if rec.get("ring_slot_bytes", 0) > 4 * 1024 * 1024:
        sys.exit(f"ring_slot_bytes exceeds 4 MB/slot in mtl_null record: {rec}")
    print(
        f"metrics OK (Linux null): draws={rec['draws']} hud_draws={rec['hud_draws']} "
        f"console_draws={rec['console_draws']} menu_draws={rec['menu_draws']} "
        f"pso_after_frame1={rec['pso_after_frame1']} ring_violations={rec['ring_violations']} "
        f"draw_violations={rec['draw_violations']} ring_slot_bytes={rec['ring_slot_bytes']}"
    )
PY
}

verify_restart_log() {
  local log_file="$1" want_restarts="$2" platform="$3"
  python3 - "$log_file" "$want_restarts" "$platform" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
want = int(sys.argv[2])
platform = sys.argv[3]

if platform == "darwin":
    inits = [
        (int(c), int(a), int(t))
        for c, a, t in re.findall(
            r"q1mtl: init complete .*metallib_cached=(\d+).*alloc_bytes=(\d+) presenter_threads=(\d+)",
            text,
        )
    ]
    shuts = [
        (m, int(a), int(t), int(pa))
        for m, a, t, pa in re.findall(
            r"q1mtl: shutdown complete mode=(\w+) backend=metal alloc_bytes=(\d+) presenter_threads=(\d+) pso_count=\d+ pso_after_frame1=(\d+)",
            text,
        )
    ]
    if len(inits) < want + 1 or len(shuts) < want + 1:
        sys.exit(f"expected >= {want + 1} init/shutdown cycles, got inits={len(inits)} shutdowns={len(shuts)}")
    leaked = [t for _, _, t, _ in shuts if t != 0]
    if leaked:
        sys.exit(f"presenter threads leaked on shutdown: {leaked}")
    late_psos = [pa for _, _, _, pa in shuts if pa != 0]
    if late_psos:
        sys.exit(f"PSOs compiled after frame 1 across restarts: {late_psos}")
    uncached = [i for i, (c, _, _) in enumerate(inits[1:], 1) if c != 1]
    if uncached:
        sys.exit(f"q1mtl.metallib was not reused across vid_restart on cycles: {uncached}")
    steady = [a for _, a, _ in inits[1:]]
    lo, hi = min(steady), max(steady)
    base = steady[0]
    drift = ((hi - lo) / base * 100.0) if base > 0 else 0.0
    if drift > 5.0:
        sys.exit(f"currentAllocatedSize drifted {drift:.2f}% (>5%) across {len(steady)} restarts: min={lo} max={hi} all={steady}")
    print(f"restart-test OK (macOS): {len(inits) - 1} vid_restarts, metallib cached on all restarts, 0 presenter threads leaked, steady alloc min={lo} max={hi} drift={drift:.2f}% (<=5%)")
else:
    inits = [
        (int(tx), int(bf), int(va))
        for tx, bf, va in re.findall(
            r"q1mtl: init complete backend=null .*active_textures=(\d+) active_buffers=(\d+) active_vaos=(\d+)",
            text,
        )
    ]
    ctxs = [
        (int(tx), int(bf), int(va))
        for tx, bf, va in re.findall(
            r"q1mtl: context destroyed backend=null active_textures=(\d+) active_buffers=(\d+) active_vaos=(\d+)",
            text,
        )
    ]
    shuts = re.findall(r"q1mtl: shutdown complete mode=(restart|full) backend=null", text)
    if len(inits) < want + 1 or len(shuts) < want + 1 or len(ctxs) < want + 1:
        sys.exit(f"expected >= {want + 1} cycles, got inits={len(inits)} shutdowns={len(shuts)} ctx_destroy={len(ctxs)}")
    bad_init = [(i, r) for i, r in enumerate(inits) if r != (0, 0, 0)]
    if bad_init:
        sys.exit(f"mtl_null resources did not return to baseline before init: {bad_init}")
    bad_ctx = [(i, r) for i, r in enumerate(ctxs) if r != (0, 0, 0)]
    if bad_ctx:
        sys.exit(f"mtl_null resources did not return to baseline on context destroy: {bad_ctx}")
    print(f"restart-test OK (Linux null): {len(inits) - 1} vid_restarts, all resource baselines (textures=0, buffers=0, vaos=0) verified across {len(ctxs)} teardowns")
PY
}

verify_shot3d_metrics() {
  local log_file="$1" platform="$2" record_file="${3:-}"
  python3 - "$log_file" "$platform" "$record_file" <<'PY'
import json, re, sys

text = open(sys.argv[1], errors="replace").read()
platform = sys.argv[2]
record_file = sys.argv[3]

if platform == "darwin":
    m = re.search(
        r"q1mtl: shutdown complete mode=full backend=metal alloc_bytes=(\d+) presenter_threads=(\d+) pso_count=(\d+) pso_after_frame1=(\d+) pso_cvar_rebuild=(\d+) ring_slot_bytes=(\d+) frames=(\d+) draws=(\d+) hud_draws=(\d+) world_draws=(\d+) lm_dirty=(\d+) alias_draws=(\d+) sprite_draws=(\d+) lm_compute=(\d+)",
        text,
    )
    if not m:
        sys.exit("missing macOS 3D shutdown metrics line")
    alloc_b, threads, pso_cnt, pso_after, pso_reb, ring_b, frames, draws, hud_d, world_d, lm_dirty, alias_d, sprite_d, lm_comp = [int(x) for x in m.groups()]
    if threads != 0:
        sys.exit(f"presenter threads leaked on shutdown: {threads}")
    if pso_cnt <= 0:
        sys.exit(f"expected pso_count > 0, got {pso_cnt}")
    if pso_after != 0:
        sys.exit(f"pso_after_frame1={pso_after} != 0 (PSOs compiled after frame 1)")
    if world_d <= 0:
        sys.exit(f"expected world_draws > 0, got {world_d}")
    if alias_d <= 0:
        sys.exit(f"expected alias_draws > 0, got {alias_d}")
    if sprite_d <= 0:
        sys.exit(f"expected sprite_draws > 0, got {sprite_d}")
    if lm_dirty <= 0:
        sys.exit(f"expected lm_dirty > 0, got {lm_dirty}")
    if lm_comp <= 0:
        sys.exit(f"expected lm_compute > 0, got {lm_comp}")
    if ring_b > 4 * 1024 * 1024:
        sys.exit(f"ring_slot_bytes={ring_b} exceeds 4 MB/slot budget")
    print(f"3D metrics OK (macOS): frames={frames} world_draws={world_d} alias_draws={alias_d} sprite_draws={sprite_d} lm_dirty={lm_dirty} lm_compute={lm_comp} pso_count={pso_cnt} pso_after_frame1={pso_after} ring_slot_bytes={ring_b} alloc_bytes={alloc_b}")
else:
    if not record_file:
        sys.exit("missing record_file path for Linux null 3D verification")
    rec = json.load(open(record_file))
    for k in (
        "world_draws", "sky_draws", "turb_draws", "alpha_draws", "bmodel_draws",
        "alias_draws", "alias_outline_draws", "alias_shell_draws", "alias_max_calls", "sprite_draws",
        "lightmap_builds", "lightmap_dirty_uploads", "lightmap_compute_dispatches", "texture_arrays_created",
    ):
        if rec.get(k, 0) <= 0:
            sys.exit(f"expected {k} > 0 in mtl_null 3D record, got {rec}")
    if rec.get("alias_max_calls", 0) > 512:
        sys.exit(f"alias_max_calls={rec.get('alias_max_calls')} exceeds 512 call cap in {rec}")
    if rec.get("lightmap_slices", 0) != 4:
        sys.exit(f"expected exact lightmap_slices == 4 (LIGHTMAP_ARRAY_GROWTH), got {rec.get('lightmap_slices')} in {rec}")
    if rec.get("pso_after_frame1", 1) != 0:
        sys.exit(f"pso_after_frame1 != 0 in mtl_null 3D record: {rec}")
    if rec.get("ring_violations", 1) != 0:
        sys.exit(f"ring_violations != 0 in mtl_null 3D record: {rec}")
    if rec.get("draw_violations", 1) != 0:
        sys.exit(f"draw_violations != 0 in mtl_null 3D record: {rec}")
    if rec.get("ring_slot_bytes", 0) > 4 * 1024 * 1024:
        sys.exit(f"ring_slot_bytes exceeds 4 MB/slot in mtl_null 3D record: {rec}")
    print(
        f"3D metrics OK (Linux null): world_draws={rec['world_draws']} sky_draws={rec['sky_draws']} "
        f"turb_draws={rec['turb_draws']} alpha_draws={rec['alpha_draws']} bmodel_draws={rec['bmodel_draws']} "
        f"alias_draws={rec['alias_draws']} alias_outlines={rec['alias_outline_draws']} "
        f"alias_shells={rec['alias_shell_draws']} alias_max_calls={rec['alias_max_calls']} "
        f"sprite_draws={rec['sprite_draws']} lightmap_slices={rec['lightmap_slices']} "
        f"lm_builds={rec['lightmap_builds']} lm_dirty={rec['lightmap_dirty_uploads']} "
        f"lm_compute={rec['lightmap_compute_dispatches']} arrays={rec['texture_arrays_created']} "
        f"pso_after_frame1={rec['pso_after_frame1']} ring_slot_bytes={rec['ring_slot_bytes']} "
        f"ring_violations={rec['ring_violations']} draw_violations={rec['draw_violations']}"
    )
PY
}

cmd_shot_3d() {
  local demo="$1"
  need_built
  acquire_lock
  no_game
  local size="${Q1M_SHOT_SIZE:-640x480}"
  local w="${size%x*}" h="${size#*x}"
  local run_dir="$Q1M_OFFSCREEN_DIR/shot3d-$demo"
  local fixture_dir="$run_dir/fixture"
  local home_dir="$run_dir/home"
  local shot_dir="$run_dir/screenshots"
  local trace_file="$run_dir/q1m-shot3d-flip.trace"
  local record_file="$run_dir/q1m-shot3d-record.json"
  local shot_log="$LOGS/q1-metal-shot3d.log"
  local basedir=""

  rm -rf "$run_dir"
  mkdir -p "$shot_dir"

  if [[ "${Q1M_SYNTHETIC:-0}" != "1" || -n "${Q1M_NQUAKE:-}" ]]; then
    die "3D shot currently requires Q1M_SYNTHETIC=1 (Q1M_NQUAKE=1 shareware mode is deferred to avoid touching game directories)"
  fi
  prepare_minimal_fixture "$fixture_dir"
  basedir="$fixture_dir"

  local cfg_path="$basedir/id1/q1m_shot3d.cfg"
  local i
  {
    print -r -- "r_dynamic 1"
    print -r -- "r_lightflicker 0"
    print -r -- "r_explosiontype 0"
    print -r -- "gl_powerupshells 0"
    print -r -- "gl_outline 0"
    print -r -- "cl_maxfps 30"
    print -r -- "showpause 0"
    print -r -- "r_drawhud 0"
    print -r -- "scr_viewsize 120"
    print -r -- "show_fps 0"
    print -r -- "scr_showram 0"
    print -r -- "scr_showturtle 0"
    print -r -- "crosshair 0"
    print -r -- "r_drawviewmodel 0"
    print -r -- "con_notifytime 0"
    print -r -- "fov 90"
    print -r -- "cl_confirmquit 0"
    print -r -- "playdemo $demo"
    for (( i = 1; i <= 6; i++ )); do print -r -- "wait"; done
    print -r -- "r_dynamic 0"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_plain_a.png"
    for (( i = 1; i <= 3; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_plain_a2.png"
    for (( i = 1; i <= 10; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_plain_b.png"
    print -r -- "cl_demospeed 0"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_base.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_drawparticles 0"
    for (( i = 1; i <= 3; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_nopart.png"
    print -r -- "r_drawentities 0"
    for (( i = 1; i <= 3; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_noents.png"
    print -r -- "r_drawentities 1"
    print -r -- "gl_outline 1"
    print -r -- "gl_outline_scale_model 4"
    print -r -- "gl_outline_color_model \"255 0 255\""
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_outline.png"
    print -r -- "gl_outline 0"
    print -r -- "gl_powerupshells 1"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_shell.png"
    print -r -- "gl_powerupshells 0"
    print -r -- "gl_smoothmodels 0"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "gl_smoothmodels 1"
    print -r -- "r_dynamic 1"
    for (( i = 1; i <= 6; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_rdyn1.png"
    print -r -- "r_dynamic 2"
    for (( i = 1; i <= 6; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_rdyn2.png"
    print -r -- "r_dynamic 0"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "r_fastsky 1"
    print -r -- "r_skycolor \"20 200 220\""
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_fastsky.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_fastsky 0"
    print -r -- "r_skyname q1mtlsky"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_skybox.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_skyname \"\""
    print -r -- "r_fastturb 1"
    print -r -- "r_watercolor \"32 140 240\""
    print -r -- "r_lavacolor \"240 64 20\""
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_fastturb.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_fastturb 0"
    print -r -- "r_drawflat 1"
    print -r -- "r_drawflat_mode 0"
    print -r -- "r_wallcolor \"200 180 80\""
    print -r -- "r_floorcolor \"80 180 200\""
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_drawflat.png"
    print -r -- "wait"
    print -r -- "r_drawflat_mode 1"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_drawflat_mode 2"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_drawflat_mode 0"
    print -r -- "r_drawflat 0"
    print -r -- "gl_caustics 1"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_caustics.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "gl_caustics 0"
    print -r -- "r_fx_fog 1"
    print -r -- "r_fx_fog_model 1"
    print -r -- "r_fx_fog_density 0.25"
    print -r -- "r_fx_fog_color_air \"180 210 235\""
    print -r -- "r_fx_fog_sky 0.6"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_fog.png"
    print -r -- "wait"
    print -r -- "r_fx_fog_model 0"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_fx_fog 0"
    print -r -- "r_lightmap 1"
    for (( i = 1; i <= 4; i++ )); do print -r -- "wait"; done
    print -r -- "screenshot q1m_3d_lightmap.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "r_lightmap 0"
    print -r -- "vid_gfxinfo"
    print -r -- "quit"
  } >"$cfg_path"

  Q1M_STATS="${Q1M_STATS:-10}" Q1M_MAX_FRAMES="${Q1M_MAX_FRAMES:-400}" Q1M_FLIP_TRACE="$trace_file" Q1M_RECORD="$record_file" Q1M_EXEC_ON_FRAME1="exec q1m_shot3d.cfg" \
    run_offscreen 120 "$basedir" "$home_dir" "$shot_log" \
      +set vid_fullscreen 0 \
      +set vid_win_width "$w" \
      +set vid_win_height "$h" \
      +set vid_hwgammacontrol 0 \
      +set cfg_save_onquit 0 \
      +set cl_mediaroot 2 \
      +set sshot_dir "$shot_dir" \
      +set sshot_format png \
      +set cl_onload console \
      +set cl_confirmquit 0 \
      -condebug

  local qcon
  for qcon in "$basedir/qw/qconsole.log" "$basedir/id1/qconsole.log"; do
    if [[ -f "$qcon" ]] && grep -q 'Host_Error:' "$qcon"; then
      grep -C 3 'Host_Error:' "$qcon" >&2 || true
      die "ezQuake hit Host_Error during 3D shot ($demo): $qcon"
    fi
  done

  if [[ "$UNAME_S" == Darwin ]]; then
    verify_no_metal_validation_errors "$shot_log"
    grep -q 'q1mtl: init complete backend=metal' "$shot_log" || die "Metal backend did not initialize: $shot_log"
    grep -q 'q1mtl: shutdown complete mode=full backend=metal.*presenter_threads=0' "$shot_log" || die "Metal backend shutdown check failed: $shot_log"
  else
    grep -q 'q1mtl: init complete backend=null' "$shot_log" || die "null backend did not initialize: $shot_log"
    grep -q 'q1mtl: shutdown complete mode=full backend=null' "$shot_log" || die "null backend did not shut down cleanly: $shot_log"
  fi
  grep -qE 'q1mtl: stats frames=[0-9]+ fps=[0-9.]+' "$shot_log" || die "Q1M_STATS did not log cleanly: $shot_log"

  local p_plain_a="$shot_dir/q1m_3d_plain_a.png"
  local p_plain_a2="$shot_dir/q1m_3d_plain_a2.png"
  local p_plain_b="$shot_dir/q1m_3d_plain_b.png"
  local p_base="$shot_dir/q1m_3d_base.png"
  local p_nopart="$shot_dir/q1m_3d_nopart.png"
  local p_noents="$shot_dir/q1m_3d_noents.png"
  local p_outline="$shot_dir/q1m_3d_outline.png"
  local p_shell="$shot_dir/q1m_3d_shell.png"
  local p_rdyn1="$shot_dir/q1m_3d_rdyn1.png"
  local p_rdyn2="$shot_dir/q1m_3d_rdyn2.png"
  local p_fastsky="$shot_dir/q1m_3d_fastsky.png"
  local p_skybox="$shot_dir/q1m_3d_skybox.png"
  local p_fastturb="$shot_dir/q1m_3d_fastturb.png"
  local p_drawflat="$shot_dir/q1m_3d_drawflat.png"
  local p_caustics="$shot_dir/q1m_3d_caustics.png"
  local p_fog="$shot_dir/q1m_3d_fog.png"
  local p_lightmap="$shot_dir/q1m_3d_lightmap.png"
  local png
  for png in "$p_plain_a" "$p_plain_a2" "$p_plain_b" "$p_base" "$p_nopart" "$p_noents" "$p_outline" "$p_shell" "$p_rdyn1" "$p_rdyn2" "$p_fastsky" "$p_skybox" "$p_fastturb" "$p_drawflat" "$p_caustics" "$p_fog" "$p_lightmap"; do
    [[ -s "$png" ]] || { tail -60 "$shot_log" >&2 || true; die "3D PNG was not written at $png: $shot_log"; }
  done

  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_base" --expect-size "${w}x${h}" --nonblank --min-mean 30 --min-stddev 15 --min-unique 16 ||
      die "3D plain world full-frame check failed: $p_base"
    "$Q1M_BIN/pngcheck" "$p_base" --expect-size "${w}x${h}" --region-frac 0.25,0.04,0.75,0.26 --nonblank --min-stddev 3 ||
      die "3D plain skydome region probe failed: $p_base"
    "$Q1M_BIN/pngcheck" "$p_fastsky" --expect-size "${w}x${h}" --region-frac 0.25,0.04,0.75,0.26 \
      --expect-mean-rgb 20,200,220 --tol 6 --max-stddev 2 --diff-from "$p_nopart" --min-diff-frac 0.30 ||
      die "3D r_fastsky region probe failed: $p_fastsky"
    "$Q1M_BIN/pngcheck" "$p_skybox" --expect-size "${w}x${h}" --region-frac 0.25,0.04,0.75,0.26 \
      --nonblank --min-mean 80 --diff-from "$p_nopart" --min-diff-frac 0.30 ||
      die "3D skybox cubemap vs skydome probe failed: $p_skybox"
    "$Q1M_BIN/pngcheck" "$p_skybox" --expect-size "${w}x${h}" --region-frac 0.25,0.04,0.75,0.26 \
      --diff-from "$p_fastsky" --min-diff-frac 0.30 ||
      die "3D skybox cubemap vs fastsky probe failed: $p_skybox"
    "$Q1M_BIN/pngcheck" "$p_plain_b" --expect-size "${w}x${h}" --region-frac 0.48,0.55,0.64,0.66 \
      --diff-from "$p_plain_a" --min-diff-frac 0.05 ||
      die "3D animated turb 2-frame delta probe failed: $p_plain_b vs $p_plain_a"
    "$Q1M_BIN/pngcheck" "$p_fastturb" --expect-size "${w}x${h}" --region-frac 0.48,0.55,0.64,0.66 \
      --expect-mean-rgb 32,140,240 --tol 8 --max-stddev 2 --diff-from "$p_nopart" --min-diff-frac 0.20 ||
      die "3D r_fastturb region probe failed: $p_fastturb"
    "$Q1M_BIN/pngcheck" "$p_drawflat" --expect-size "${w}x${h}" --region-frac 0.22,0.34,0.40,0.62 \
      --nonblank --diff-from "$p_nopart" --min-diff-frac 0.25 ||
      die "3D r_drawflat wall region probe failed: $p_drawflat"
    "$Q1M_BIN/pngcheck" "$p_drawflat" --expect-size "${w}x${h}" --region-frac 0.20,0.74,0.45,0.92 \
      --nonblank --diff-from "$p_nopart" --min-diff-frac 0.25 ||
      die "3D r_drawflat floor region probe failed: $p_drawflat"
    "$Q1M_BIN/pngcheck" "$p_caustics" --expect-size "${w}x${h}" --region-frac 0.45,0.34,0.66,0.50 \
      --nonblank --diff-from "$p_nopart" --min-diff-frac 0.30 ||
      die "3D gl_caustics underwater region probe failed: $p_caustics"
    "$Q1M_BIN/pngcheck" "$p_fog" --expect-size "${w}x${h}" --region-frac 0.20,0.34,0.78,0.66 \
      --nonblank --min-mean 110 --diff-from "$p_nopart" --min-diff-frac 0.30 ||
      die "3D fog region probe failed: $p_fog"
    "$Q1M_BIN/pngcheck" "$p_lightmap" --expect-size "${w}x${h}" --region-frac 0.20,0.34,0.78,0.66 \
      --nonblank --min-mean 30 --min-stddev 8 --diff-from "$p_nopart" --min-diff-frac 0.20 ||
      die "3D r_lightmap region probe failed: $p_lightmap"
    "$Q1M_BIN/pngcheck" "$p_plain_a2" --expect-size "${w}x${h}" --region-frac 0.30,0.42,0.49,0.63 \
      --diff-from "$p_plain_a" --min-diff-frac 0.03 ||
      die "3D rotating MDL lerp 2-frame delta probe failed: $p_plain_a2 vs $p_plain_a"
    "$Q1M_BIN/pngcheck" "$p_outline" --expect-size "${w}x${h}" --region-frac 0.26,0.38,0.52,0.66 \
      --diff-from "$p_nopart" --min-diff-frac 0.03 ||
      die "3D gl_outline 1 model outline probe failed: $p_outline vs $p_nopart"
    "$Q1M_BIN/pngcheck" "$p_shell" --expect-size "${w}x${h}" --region-frac 0.30,0.42,0.49,0.63 \
      --diff-from "$p_nopart" --min-diff-frac 0.05 ||
      die "3D gl_powerupshells 1 powerup shell tint probe failed: $p_shell vs $p_nopart"
    "$Q1M_BIN/pngcheck" "$p_nopart" --expect-size "${w}x${h}" --region-frac 0.58,0.41,0.64,0.48 \
      --diff-from "$p_noents" --min-diff-frac 0.05 ||
      die "3D sprite entity visibility probe failed: $p_nopart vs $p_noents"
    "$Q1M_BIN/pngcheck" "$p_base" --expect-size "${w}x${h}" --region-frac 0.15,0.25,0.50,0.65 \
      --diff-from "$p_nopart" --min-diff-frac 0.005 ||
      die "3D explosion particles visibility probe failed: $p_base vs $p_nopart"
    "$Q1M_BIN/pngcheck" "$p_rdyn1" --expect-size "${w}x${h}" --region-frac 0.15,0.34,0.85,0.92 \
      --diff-from "$p_nopart" --min-diff-frac 0.03 ||
      die "3D r_dynamic 1 dlight visibility probe failed: $p_rdyn1 vs $p_nopart"
    "$Q1M_BIN/pngcheck" "$p_rdyn2" --expect-size "${w}x${h}" --region-frac 0.15,0.34,0.85,0.92 \
      --diff-from "$p_nopart" --min-diff-frac 0.03 ||
      die "3D r_dynamic 2 dlight visibility probe failed: $p_rdyn2 vs $p_nopart"
    "$Q1M_BIN/pngcheck" "$p_rdyn2" --expect-size "${w}x${h}" \
      --diff-from "$p_rdyn1" --max-mae 1.0 ||
      die "3D r_dynamic 2 vs r_dynamic 1 MAE <= 1/255 check failed: $p_rdyn2 vs $p_rdyn1"
    verify_shot3d_metrics "$shot_log" darwin
  else
    verify_shot3d_metrics "$shot_log" linux "$record_file"
  fi

  [[ -s "$trace_file" ]] || die "Q1M_FLIP_TRACE was not written at $trace_file"
  python3 "$SHARED/applauncher/flipread.py" --window 4 "$trace_file" || die "../shared/applauncher/flipread.py failed on $trace_file"
  say "off-screen 3D shot ($demo) + metrics + flipread passed ($shot_dir, $shot_log)"
  grep -E 'q1mtl: (init|stats|shutdown)' "$shot_log" | tail -8 || true
}

cmd_shot() {
  if [[ -n "${1:-}" ]]; then
    cmd_shot_3d "$1"
    return $?
  fi
  need_built
  acquire_lock
  no_game
  local size="${Q1M_SHOT_SIZE:-640x480}"
  local w="${size%x*}" h="${size#*x}"
  local clear_rgb="${Q1M_CLEAR_RGB:-64 160 224}"
  local clear_csv="${clear_rgb// /,}"
  local run_dir="$Q1M_OFFSCREEN_DIR/shot"
  local fixture_dir="$run_dir/fixture"
  local home_dir="$run_dir/home"
  local shot_dir="$run_dir/screenshots"
  local clear_png="$shot_dir/q1m_clear.png"
  local console_png="$shot_dir/q1m_console.png"
  local menu_png="$shot_dir/q1m_menu.png"
  local trace_file="$run_dir/q1m-shot-flip.trace"
  local record_file="$run_dir/q1m-shot-record.json"
  local shot_log="$LOGS/q1-metal-shot.log"

  rm -rf "$run_dir"
  mkdir -p "$shot_dir"
  prepare_minimal_fixture "$fixture_dir"

  {
    print -r -- "r_drawhud 0"
    print -r -- "gl_clear 1"
    print -r -- "gl_clearColor \"$clear_rgb\""
    local i
    for (( i = 1; i <= 8; i++ )); do
      print -r -- "wait"
    done
    print -r -- "screenshot q1m_clear.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "gl_clearColor \"0 0 0\""
    print -r -- "r_drawhud 1"
    print -r -- "echo \"Q1MTL 2D CONSOLE CHECKER PATTERN 0123456789 ABCDEFGHIJKLMNOPQRSTUVWXYZ\""
    print -r -- "echo \"Q1MTL METAL BUFFER RING ATLAS CHARSET VERIFICATION LINE TWO\""
    print -r -- "echo \"Q1MTL MIXED SAMPLING NEAREST FONT ALPHA TEST LINE THREE\""
    print -r -- "echo \"Q1MTL CONSOLE GLYPH CHECKER ROW FOUR 9876543210\""
    for (( i = 1; i <= 8; i++ )); do
      print -r -- "wait"
    done
    print -r -- "screenshot q1m_console.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "togglemenu"
    for (( i = 1; i <= 8; i++ )); do
      print -r -- "wait"
    done
    print -r -- "screenshot q1m_menu.png"
    print -r -- "wait"
    print -r -- "wait"
    print -r -- "vid_gfxinfo"
    print -r -- "quit"
  } >"$fixture_dir/id1/q1m_shot.cfg"

  Q1M_STATS="${Q1M_STATS:-5}" Q1M_FLIP_TRACE="$trace_file" Q1M_RECORD="$record_file" Q1M_EXEC_ON_FRAME1="exec q1m_shot.cfg" \
    run_offscreen 90 "$fixture_dir" "$home_dir" "$shot_log" \
      +set vid_fullscreen 0 \
      +set vid_win_width "$w" \
      +set vid_win_height "$h" \
      +set vid_hwgammacontrol 0 \
      +set cfg_save_onquit 0 \
      +set cl_mediaroot 2 \
      +set sshot_dir "$shot_dir" \
      +set sshot_format png

  if [[ "$UNAME_S" == Darwin ]]; then
    verify_no_metal_validation_errors "$shot_log"
    grep -q 'q1mtl: init complete backend=metal' "$shot_log" || die "Metal backend did not initialize: $shot_log"
    grep -q 'q1mtl: shutdown complete mode=full backend=metal.*presenter_threads=0' "$shot_log" || die "Metal backend shutdown check failed: $shot_log"
  else
    grep -q 'q1mtl: init complete backend=null' "$shot_log" || die "null backend did not initialize: $shot_log"
    grep -q 'q1mtl: shutdown complete mode=full backend=null' "$shot_log" || die "null backend did not shut down cleanly: $shot_log"
  fi
  grep -qE 'q1mtl: stats frames=[0-9]+ fps=[0-9.]+' "$shot_log" || die "Q1M_STATS did not log cleanly: $shot_log"

  [[ -s "$clear_png" ]] || { tail -60 "$shot_log" >&2 || true; die "off-screen clear PNG was not written at $clear_png: $shot_log"; }
  "$Q1M_BIN/pngcheck" "$clear_png" --expect-size "${w}x${h}" --expect-rgb "$clear_csv" --tol 1 || die "clear-color PNG verification failed: $clear_png"

  if [[ "$UNAME_S" == Darwin ]]; then
    [[ -s "$console_png" ]] || { tail -60 "$shot_log" >&2 || true; die "off-screen console PNG was not written at $console_png: $shot_log"; }
    [[ -s "$menu_png" ]] || { tail -60 "$shot_log" >&2 || true; die "off-screen menu PNG was not written at $menu_png: $shot_log"; }
    "$Q1M_BIN/pngcheck" "$console_png" \
      --expect-size "${w}x${h}" \
      --nonblank \
      --min-mean 20 \
      --min-stddev 15 \
      --min-unique 4 || { grep -E 'q1mtl: (init|stats|shutdown)' "$shot_log" | tail -8 >&2 || true; die "console 2D PNG full-frame verification failed: $console_png"; }
    "$Q1M_BIN/pngcheck" "$console_png" \
      --expect-size "${w}x${h}" \
      --region-frac 0.02,0.50,0.95,0.98 \
      --nonblank \
      --min-stddev 20 \
      --checker --min-checker-edges 120 --min-checker-contrast 40 || { grep -E 'q1mtl: (init|stats|shutdown)' "$shot_log" | tail -8 >&2 || true; die "console 2D PNG conchars checker region probe failed: $console_png"; }
    "$Q1M_BIN/pngcheck" "$menu_png" \
      --expect-size "${w}x${h}" \
      --nonblank \
      --min-mean 15 \
      --min-stddev 15 \
      --min-unique 6 \
      --diff-from "$console_png" --min-diff-frac 0.02 || { grep -E 'q1mtl: (init|stats|shutdown)' "$shot_log" | tail -8 >&2 || true; die "menu 2D PNG verification failed: $menu_png"; }
    verify_shot_metrics "$shot_log" darwin
  else
    verify_shot_metrics "$shot_log" linux "$record_file"
  fi

  [[ -s "$trace_file" ]] || die "Q1M_FLIP_TRACE was not written at $trace_file"
  python3 "$SHARED/applauncher/flipread.py" --window 4 "$trace_file" || die "../shared/applauncher/flipread.py failed on $trace_file"
  say "off-screen 2D shot + metrics + Q1M_STATS + flipread passed ($shot_dir, $shot_log)"
  grep -E 'q1mtl: (init|stats|shutdown)' "$shot_log" | tail -8 || true
}

cmd_restart_test() {
  need_built
  acquire_lock
  no_game
  local want="${Q1M_RESTARTS:-20}"
  local size="${Q1M_SHOT_SIZE:-640x480}"
  local w="${size%x*}" h="${size#*x}"
  local run_dir="$Q1M_OFFSCREEN_DIR/restart"
  local fixture_dir="$run_dir/fixture"
  local home_dir="$run_dir/home"
  local restart_log="$LOGS/q1-metal-restart.log"

  rm -rf "$run_dir"
  prepare_minimal_fixture "$fixture_dir"

  mkdir -p "$fixture_dir/qw"
  Q1M_STATS="${Q1M_STATS:-5}" Q1M_RESTART_COUNT="$want" \
    run_offscreen 180 "$fixture_dir" "$home_dir" "$restart_log" -condebug +set gl_max_size 8192 \
      +set vid_fullscreen 0 \
      +set vid_win_width "$w" \
      +set vid_win_height "$h" \
      +set vid_hwgammacontrol 0 \
      +set cfg_save_onquit 0

  if [[ "$UNAME_S" == Darwin ]]; then
    verify_no_metal_validation_errors "$restart_log"
  fi
  grep -qE 'q1mtl: stats frames=[0-9]+ fps=[0-9.]+' "$restart_log" || die "Q1M_STATS did not log during restart-test: $restart_log"
  local console="$fixture_dir/qw/qconsole.log"
  [[ -s "$console" ]] || die "missing restart qconsole.log"
  if grep -aE "Can.t register variable|texture sizes bigger than" "$console"; then
    die "renderer warnings during startup or restart"
  fi
  verify_restart_log "$restart_log" "$want" "$Q1M_PLATFORM" || { tail -60 "$restart_log" >&2 || true; die "restart-test verification failed: $restart_log"; }
  say "restart-test passed ($restart_log)"
}

resolve_game_dir() {
  if [[ -n "${Q1M_BASEDIR:-}" ]]; then
    [[ -d "$Q1M_BASEDIR/id1" ]] || die "Q1M_BASEDIR has no id1/ directory: $Q1M_BASEDIR"
    print -r -- "$Q1M_BASEDIR"
    return 0
  fi
  if [[ ! -f "$Q1M_GAME/id1/pak0.pak" ]]; then
    seed_game_from_q1 >&2 || true
  fi
  if [[ -d "$Q1M_GAME/id1" ]]; then
    print -r -- "$Q1M_GAME"
    return 0
  fi
  die "no Quake data found (checked Q1M_BASEDIR, $Q1M_GAME/id1, and read-only seed $WORK/q1/nquake)"
}

cmd_play() {
  local is_debug="$1"
  shift
  [[ "$UNAME_S" == Darwin ]] || die "play/debug requires macOS"
  no_game
  q1m_running && die "ezQuake (metal) runs already: scripts/q1-metal.zsh stop first"
  local basedir
  basedir=$(resolve_game_dir)
  mkdir -p "$LOGS"

  local fps="${Q1M_FPS:-$(pref_get fps)}"
  local hud="${MTL_HUD_ENABLED:-$(pref_get metal_hud)}"
  local dbg="${Q1M_DEBUG:-$(pref_get debug_logging)}"
  [[ "$fps" == <-> ]] || die "Q1M_FPS must be a non-negative integer: '$fps'"

  if [[ -x "$Q1M_APP/Contents/MacOS/launch" && -f "$Q1M_APP/Contents/Resources/launcher.conf" ]]; then
    [[ -x "$Q1M_APP/Contents/MacOS/$Q1M_EXE_NAME" && -f "$Q1M_APP/Contents/Resources/q1mtl.metallib" ]] ||
      die "$Q1M_APP is incomplete: run scripts/q1-metal.zsh install"
    local built staged
    for built staged in \
      "$Q1M_BIN/$Q1M_EXE_NAME" "MacOS/$Q1M_EXE_NAME" "$Q1M_BIN/q1mtl.metallib" Resources/q1mtl.metallib \
      "$Q1M_IW_BUILD/ironwail" MacOS/ironwail "$Q1M_IW_BUILD/iwmtl.metallib" Resources/iwmtl.metallib; do
      [[ ! -f "$Q1M_APP/Contents/$staged" || ! "$built" -nt "$Q1M_APP/Contents/$staged" ]] ||
        die "$Q1M_APP is older than $built: run scripts/q1-metal.zsh install"
    done
    local -a open_env=(
      --env "APPLAUNCHER_PLAY=1"
      --env "QOM_GAME_DIR=$Q1M_PLAYER"
      --env "Q1M_GAME=$basedir"
      --env "QOM_LOGS=$LOGS"
      --env "Q1M_PRESENT=${Q1M_PRESENT:-async}"
      --env "Q1M_ONE_ON_ITS_WAY=${Q1M_ONE_ON_ITS_WAY:-1}"
      --env "Q1M_FPS=$fps"
    )
    if [[ "${Q1M_SPACE:-1}" != "0" ]]; then
      open_env+=(--env "SDL_VIDEO_MAC_FULLSCREEN_SPACES=1")
    else
      open_env+=(--env "SDL_VIDEO_MAC_FULLSCREEN_SPACES=0")
    fi
    if [[ -n "${Q1M_WINDOW:-}" ]]; then
      [[ "$Q1M_WINDOW" == <->x<-> ]] || die "Q1M_WINDOW must be WIDTHxHEIGHT: '$Q1M_WINDOW'"
      open_env+=(--env "Q1M_VIDEO=+set vid_fullscreen 0 +set vid_win_width ${Q1M_WINDOW%x*} +set vid_win_height ${Q1M_WINDOW#*x}")
    fi
    local -a extra_args=()
    if (( is_debug )); then
      open_env+=(
        --env "Q1M_DEBUG=1"
        --env "Q1M_STATS=${Q1M_STATS:-250}"
        --env "MTL_HUD_ENABLED=${MTL_HUD_ENABLED:-1}"
        --env "MTL_DEBUG_LAYER=${Q1M_DEBUG_LAYER:-1}"
      )
      extra_args+=(+set developer 1)
      say "opening $Q1M_APP (debug) from $basedir -> $Q1M_LOG"
    else
      if [[ "$hud" == 1 ]]; then
        open_env+=(--env "MTL_HUD_ENABLED=1")
      fi
      if [[ "$dbg" == 1 ]]; then
        open_env+=(--env "Q1M_STATS=${Q1M_STATS:-1000}")
        [[ -n "${Q1M_FLIP_TRACE:-}" ]] || open_env+=(--env "Q1M_FLIP_TRACE=$LOGS/flip-trace.log")
        extra_args+=(-condebug)
      elif [[ -n "${Q1M_STATS:-}" ]]; then
        open_env+=(--env "Q1M_STATS=$Q1M_STATS")
      fi
      say "opening $Q1M_APP from $basedir -> $Q1M_LOG"
    fi
    local v
    for v in Q1M_FPS_IN_ARGS Q1M_LAUNCH_ARGS Q1M_FLIP_TRACE Q1M_PRESENT_LEAD Q1M_INPLACE_GAMMA Q1M_FORCE_PRESENT_PASS Q1M_MEMORYLESS_DEPTH MTL_SHADER_VALIDATION; do
      [[ -z "${(P)v:-}" ]] || open_env+=(--env "$v=${(P)v}")
    done
    if (( $# + $#extra_args )); then
      ${Q1M_TEST_OPEN:-open} -n -a "$Q1M_APP" "${open_env[@]}" --args "${extra_args[@]}" "$@" || die "macOS could not open $Q1M_APP"
    else
      ${Q1M_TEST_OPEN:-open} -n -a "$Q1M_APP" "${open_env[@]}" || die "macOS could not open $Q1M_APP"
    fi
    return 0
  fi

  need_built
  local -a vid_args=()
  if [[ -n "${Q1M_WINDOW:-}" ]]; then
    [[ "$Q1M_WINDOW" == <->x<-> ]] || die "Q1M_WINDOW must be WIDTHxHEIGHT: '$Q1M_WINDOW'"
    local ww="${Q1M_WINDOW%x*}" wh="${Q1M_WINDOW#*x}"
    vid_args=(+set vid_fullscreen 0 +set vid_win_width "$ww" +set vid_win_height "$wh")
  else
    vid_args=(+set vid_fullscreen 1 +set vid_usedesktopres 1)
  fi

  mkdir -p "$Q1M_HOME"
  local -a env_cmd=(
    HOME="$Q1M_HOME"
    QOM_GAME_DIR="$Q1M_PLAYER"
    Q1M_GAME="$basedir"
    QOM_LOGS="$LOGS"
    Q1M_FPS="$fps"
    Q1M_PRESENT="${Q1M_PRESENT:-async}"
    Q1M_ONE_ON_ITS_WAY="${Q1M_ONE_ON_ITS_WAY:-1}"
    Q1M_METALLIB="$Q1M_BIN/q1mtl.metallib"
  )
  if [[ "${Q1M_SPACE:-1}" != "0" ]]; then
    env_cmd+=(SDL_VIDEO_MAC_FULLSCREEN_SPACES=1)
  fi
  local -a extra_args=(+cl_maxfps "$fps" +set vid_hwgammacontrol 0)
  if (( is_debug )); then
    env_cmd+=(
      Q1M_DEBUG=1
      Q1M_STATS="${Q1M_STATS:-250}"
      MTL_HUD_ENABLED="${MTL_HUD_ENABLED:-1}"
      MTL_DEBUG_LAYER="${Q1M_DEBUG_LAYER:-1}"
    )
    extra_args+=(+set developer 1)
    say "starting ezQuake (metal, debug) from $basedir -> $Q1M_LOG"
  else
    if [[ "$hud" == 1 ]]; then
      env_cmd+=(MTL_HUD_ENABLED=1)
    fi
    if [[ "$dbg" == 1 ]]; then
      env_cmd+=(Q1M_STATS="${Q1M_STATS:-1000}" Q1M_FLIP_TRACE="${Q1M_FLIP_TRACE:-$LOGS/flip-trace.log}")
      extra_args+=(-condebug)
    fi
    say "starting ezQuake (metal) from $basedir -> $Q1M_LOG"
  fi

  env "${env_cmd[@]}" "$Q1M_BIN/$Q1M_EXE_NAME" -basedir "$basedir" "${vid_args[@]}" "${extra_args[@]}" "$@" \
    >"$Q1M_LOG" 2>&1
}

verify_image_format() {
  local img_path="$1" want_fmt="$2" want_w="$3" want_h="$4" check_nonblank="$5"
  [[ -s "$img_path" ]] || die "screenshot was not written: $img_path"
  if [[ "$want_fmt" == "png" ]]; then
    if (( check_nonblank )); then
      "$Q1M_BIN/pngcheck" "$img_path" --expect-size "${want_w}x${want_h}" --nonblank --min-mean 20 --min-stddev 10 --min-unique 8 ||
        die "PNG verification failed: $img_path"
    else
      "$Q1M_BIN/pngcheck" "$img_path" --expect-size "${want_w}x${want_h}" ||
        die "PNG size verification failed: $img_path"
    fi
    return 0
  fi

  python3 - "$img_path" "$want_fmt" "$want_w" "$want_h" "$check_nonblank" <<'PY' || die "$want_fmt verification failed: $img_path"
import struct, sys

path, fmt, want_w, want_h, nonblank = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
data = open(path, "rb").read()

if fmt == "tga":
    if len(data) < 18:
        sys.exit(f"TGA too short ({len(data)} bytes): {path}")
    id_len, cmap_type, img_type = struct.unpack_from("<BBB", data, 0)
    w, h, bpp, desc = struct.unpack_from("<HHBB", data, 12)
    if img_type not in (2, 10):
        sys.exit(f"TGA unsupported image type {img_type}: {path}")
    if bpp not in (24, 32):
        sys.exit(f"TGA unexpected bpp {bpp}: {path}")
    if w != want_w or h != want_h:
        sys.exit(f"TGA size {w}x{h} != {want_w}x{want_h}: {path}")
    stride = bpp // 8
    pos = 18 + id_len
    if img_type == 2:
        need = w * h * stride
        if len(data) < pos + need:
            sys.exit(f"TGA truncated pixel data: have {len(data) - pos}, need {need}")
        pix = data[pos:pos + need]
    else:
        out = bytearray()
        total = w * h
        while len(out) < total * stride and pos < len(data):
            hdr = data[pos]
            pos += 1
            cnt = (hdr & 0x7F) + 1
            if hdr & 0x80:
                px = data[pos:pos + stride]
                pos += stride
                out.extend(px * cnt)
            else:
                n = cnt * stride
                out.extend(data[pos:pos + n])
                pos += n
        if len(out) < total * stride:
            sys.exit(f"TGA RLE truncated: {len(out)} < {total * stride}")
        pix = bytes(out)
    if nonblank:
        step = max(1, (w * h) // 4096) * stride
        samples = [pix[i] for i in range(0, len(pix), step)]
        mean_v = sum(samples) / max(len(samples), 1)
        uniq = len(set(samples))
        if mean_v < 15.0 or uniq < 6:
            sys.exit(f"TGA appears blank/flat (mean={mean_v:.1f}, uniq={uniq}): {path}")
    print(f"TGA OK: {path} {w}x{h} bpp={bpp} type={img_type}")
elif fmt == "jpg":
    if len(data) < 4 or data[0:2] != b"\xff\xd8" or data[-2:] != b"\xff\xd9":
        sys.exit(f"JPEG missing SOI/EOI markers: {path}")
    pos = 2
    found_w = found_h = 0
    while pos + 4 <= len(data):
        if data[pos] != 0xFF:
            pos += 1
            continue
        while pos < len(data) and data[pos] == 0xFF:
            pos += 1
        if pos >= len(data):
            break
        marker = data[pos]
        pos += 1
        if marker in (0xD8, 0xD9, 0x01) or (0xD0 <= marker <= 0xD7):
            continue
        if pos + 2 > len(data):
            break
        seglen = struct.unpack_from(">H", data, pos)[0]
        if marker in (0xC0, 0xC1, 0xC2, 0xC3) and seglen >= 7 and pos + 7 <= len(data):
            found_h, found_w = struct.unpack_from(">HH", data, pos + 3)
            break
        pos += seglen
    if found_w != want_w or found_h != want_h:
        sys.exit(f"JPEG size {found_w}x{found_h} != {want_w}x{want_h}: {path}")
    print(f"JPEG header OK: {path} {found_w}x{found_h} ({len(data)} bytes)")
else:
    sys.exit(f"unknown format: {fmt}")
PY

  if [[ "$want_fmt" == "jpg" ]] && (( check_nonblank )) && [[ "$UNAME_S" == Darwin ]]; then
    local tmp_png="${img_path}.decode.png"
    sips -s format png "$img_path" --out "$tmp_png" >/dev/null 2>&1 || die "sips JPEG decode failed: $img_path"
    "$Q1M_BIN/pngcheck" "$tmp_png" --expect-size "${want_w}x${want_h}" --nonblank --min-mean 20 --min-stddev 10 --min-unique 8 ||
      die "decoded JPEG pixel check failed: $img_path"
    rm -f "$tmp_png"
  fi
}

verify_feature_pass_metrics() {
  local label="$1" log_file="$2" platform="$3" record_file="$4" expect_spec="$5"
  python3 - "$label" "$log_file" "$platform" "$record_file" "$expect_spec" <<'PY'
import json, re, sys

label, log_file, platform, record_file, expect_spec = sys.argv[1:6]
text = open(log_file, errors="replace").read()
want = {}
for tok in expect_spec.split():
    if "=" in tok:
        k, v = tok.split("=", 1)
        want[k] = v

if not re.search(r"q1mtl: stats frames=\d+ fps=[0-9.]+ .*present_inplace=\d+ present_post=\d+ enc_per_frame=[0-9.]+", text):
    sys.exit(f"[{label}] Q1M_STATS line missing present_inplace/present_post/enc_per_frame in {log_file}")

if platform == "darwin":
    m = re.search(
        r"q1mtl: shutdown complete mode=full backend=metal alloc_bytes=(\d+) presenter_threads=(\d+) "
        r"pso_count=(\d+) pso_after_frame1=(\d+) pso_cvar_rebuild=(\d+) ring_slot_bytes=(\d+) "
        r"frames=(\d+) draws=(\d+) hud_draws=(\d+) world_draws=(\d+) lm_dirty=(\d+) alias_draws=(\d+) "
        r"sprite_draws=(\d+) lm_compute=(\d+) .*?present_inplace=(\d+) present_post=(\d+) "
        r"render_encoders=(\d+) enc_per_frame=([0-9.]+) world_outlines=(\d+)",
        text,
    )
    if not m:
        sys.exit(f"[{label}] missing macOS feature-check shutdown line in {log_file}")
    (alloc_b, threads, pso_cnt, pso_after, pso_reb, ring_b, frames, draws, hud_d, world_d,
     lm_dirty, alias_d, sprite_d, lm_comp, p_inplace, p_post, r_enc, enc_pf, w_out) = (
        int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4)), int(m.group(5)),
        int(m.group(6)), int(m.group(7)), int(m.group(8)), int(m.group(9)), int(m.group(10)),
        int(m.group(11)), int(m.group(12)), int(m.group(13)), int(m.group(14)), int(m.group(15)),
        int(m.group(16)), int(m.group(17)), float(m.group(18)), int(m.group(19)),
    )
    if threads != 0:
        sys.exit(f"[{label}] presenter threads leaked: {threads}")
    if pso_after != 0:
        sys.exit(f"[{label}] pso_after_frame1={pso_after} != 0")
    if ring_b > 4 * 1024 * 1024:
        sys.exit(f"[{label}] ring_slot_bytes={ring_b} > 4 MB")
    if frames <= 0 or world_d <= 0:
        sys.exit(f"[{label}] expected frames>0 and world_draws>0, got frames={frames} world_draws={world_d}")
    rec = None
else:
    rec = json.load(open(record_file))
    if rec.get("pso_after_frame1", 1) != 0:
        sys.exit(f"[{label}] pso_after_frame1 != 0 in {rec}")
    if rec.get("ring_violations", 1) != 0 or rec.get("draw_violations", 1) != 0:
        sys.exit(f"[{label}] violations != 0 in {rec}")
    if rec.get("ring_slot_bytes", 0) > 4 * 1024 * 1024:
        sys.exit(f"[{label}] ring_slot_bytes > 4 MB in {rec}")
    if rec.get("frames", 0) <= 0 or rec.get("world_draws", 0) <= 0:
        sys.exit(f"[{label}] expected frames>0 and world_draws>0 in {rec}")
    ctx_m = re.search(
        r"q1mtl: context destroyed backend=null active_textures=(\d+) active_buffers=(\d+) active_vaos=(\d+) active_fb_textures=(\d+)",
        text,
    )
    if not ctx_m or tuple(int(x) for x in ctx_m.groups()) != (0, 0, 0, 0):
        sys.exit(f"[{label}] Linux null context teardown leaked resources in {log_file}")
    p_inplace = int(rec.get("present_inplace", 0))
    p_post = int(rec.get("present_post", 0))
    enc_pf = float(rec.get("enc_per_frame", 0.0))
    w_out = int(rec.get("world_outline_draws", 0))
    frames = int(rec.get("frames", 0))
    pso_cnt = int(rec.get("pso_count", 0))

if want.get("inplace") == "1" and p_inplace <= 0:
    sys.exit(f"[{label}] expected present_inplace > 0, got {p_inplace}")
if want.get("inplace") == "0" and p_inplace != 0:
    sys.exit(f"[{label}] expected present_inplace == 0, got {p_inplace}")
if want.get("post") == "1" and p_post <= 0:
    sys.exit(f"[{label}] expected present_post > 0, got {p_post}")
if want.get("post") == "0" and p_post != 0:
    sys.exit(f"[{label}] expected present_post == 0, got {p_post}")
if "max_enc" in want and enc_pf > float(want["max_enc"]):
    sys.exit(f"[{label}] enc_per_frame={enc_pf:.2f} > max_enc={want['max_enc']}")
if "min_enc" in want and enc_pf < float(want["min_enc"]):
    sys.exit(f"[{label}] enc_per_frame={enc_pf:.2f} < min_enc={want['min_enc']}")
if want.get("world_outlines") == "1" and w_out <= 0:
    sys.exit(f"[{label}] expected world_outlines > 0, got {w_out}")
if want.get("world_outlines") == "0" and w_out != 0:
    sys.exit(f"[{label}] expected world_outlines == 0, got {w_out}")

if rec is not None:
    if "fb_w" in want and int(rec.get("fb_std_width", 0)) != int(want["fb_w"]):
        sys.exit(f"[{label}] fb_std_width={rec.get('fb_std_width')} != {want['fb_w']}")
    if "fb_h" in want and int(rec.get("fb_std_height", 0)) != int(want["fb_h"]):
        sys.exit(f"[{label}] fb_std_height={rec.get('fb_std_height')} != {want['fb_h']}")
    if "fb_samples" in want and int(rec.get("fb_std_samples", 0)) != int(want["fb_samples"]):
        sys.exit(f"[{label}] fb_std_samples={rec.get('fb_std_samples')} != {want['fb_samples']}")
    if "fb_hdr" in want and int(rec.get("fb_std_hdr", 0)) != int(want["fb_hdr"]):
        sys.exit(f"[{label}] fb_std_hdr={rec.get('fb_std_hdr')} != {want['fb_hdr']}")
    if "fb_hud" in want and int(rec.get("fb_hud_used", 0)) != int(want["fb_hud"]):
        sys.exit(f"[{label}] fb_hud_used={rec.get('fb_hud_used')} != {want['fb_hud']}")
    if "fxaa" in want and int(rec.get("fxaa_preset", 0)) != int(want["fxaa"]):
        sys.exit(f"[{label}] fxaa_preset={rec.get('fxaa_preset')} != {want['fxaa']}")
    if "tonemap" in want and int(rec.get("tonemap_used", 0)) != int(want["tonemap"]):
        sys.exit(f"[{label}] tonemap_used={rec.get('tonemap_used')} != {want['tonemap']}")
    if "world_normals" in want and int(rec.get("world_normals_allocated", 0)) != int(want["world_normals"]):
        sys.exit(f"[{label}] world_normals_allocated={rec.get('world_normals_allocated')} != {want['world_normals']}")

print(
    f"feature-check [{label}] OK ({platform}): frames={frames} pso={pso_cnt} pso_after_frame1=0 "
    f"present_inplace={p_inplace} present_post={p_post} enc_per_frame={enc_pf:.2f} world_outlines={w_out}"
)
PY
}

cmd_feature_check() {
  need_built
  acquire_lock
  no_game
  if [[ "${Q1M_SYNTHETIC:-0}" != "1" || -n "${Q1M_NQUAKE:-}" ]]; then
    die "feature-check requires Q1M_SYNTHETIC=1 (Q1M_NQUAKE=1 shareware mode is not used for feature-check)"
  fi
  local size="${Q1M_SHOT_SIZE:-640x480}"
  local w="${size%x*}" h="${size#*x}"
  local scaled_up_w=$(( w * 2 )) scaled_up_h=$(( h * 2 ))
  local scaled_dn_w=$(( w / 2 )) scaled_dn_h=$(( h / 2 ))
  local run_dir="$Q1M_OFFSCREEN_DIR/fc"
  if (( ${#run_dir} + 44 >= 126 )); then
    STAGE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/q1m-fc.XXXXXX")
    run_dir="$STAGE_DIR"
  fi
  local fixture_dir="$run_dir/fixture"
  local summary_log="$LOGS/q1-metal-feature-check.log"
  local nonblank_flag=0
  [[ "$UNAME_S" == Darwin ]] && nonblank_flag=1

  rm -rf "$run_dir"
  mkdir -p "$run_dir" "$LOGS"
  : >"$summary_log"
  prepare_minimal_fixture "$fixture_dir"

  run_feature_pass() {
    local name="$1" extra_env_str="$2" expect_spec="$3" cfg_body="$4"
    shift 4
    local pass_dir="$run_dir/$name"
    local home_dir="$pass_dir/home"
    local shot_dir="$pass_dir/shots"
    local pass_log="$pass_dir/$name.log" console="$pass_dir/console.log"
    local record_file="$pass_dir/$name-record.json"
    local cfg_name="q1m_fc_${name}.cfg"
    local cfg_path="$pass_dir/fixture/id1/$cfg_name"

    mkdir -p "$shot_dir"
    cp -R "$fixture_dir" "$pass_dir/fixture"
    print -r -- "$cfg_body" >"$cfg_path"

    local -a pass_env=(
      Q1M_STATS="${Q1M_STATS:-5}"
      Q1M_MAX_FRAMES="${Q1M_MAX_FRAMES:-200}"
      Q1M_RECORD="$record_file"
      Q1M_EXEC_ON_FRAME1="exec $cfg_name"
    )
    if [[ -n "$extra_env_str" ]]; then
      local kv
      for kv in ${=extra_env_str}; do
        pass_env+=("$kv")
      done
    fi

    env "${pass_env[@]}" \
      Q1M_OFFSCREEN=1 \
      SDL_VIDEODRIVER=dummy \
      SDL_AUDIODRIVER=dummy \
      HOME="$home_dir" \
      Q1M_METALLIB="$Q1M_BIN/q1mtl.metallib" \
      python3 -c '
import os, subprocess, sys
timeout_s = int(sys.argv[1])
log_path = sys.argv[2]
cmd = sys.argv[3:]
with open(log_path, "wb") as lf:
    try:
        rc = subprocess.run(cmd, stdout=lf, stderr=subprocess.STDOUT, timeout=timeout_s).returncode
    except subprocess.TimeoutExpired:
        lf.write(f"\nq1mtl: TIMEOUT after {timeout_s}s\n".encode())
        sys.exit(124)
sys.exit(rc)
' 90 "$pass_log" \
      "$Q1M_BIN/$Q1M_EXE_NAME" \
        -basedir "$pass_dir/fixture" \
        +set vid_fullscreen 0 \
        +set vid_win_width "$w" \
        +set vid_win_height "$h" \
        +set vid_hwgammacontrol 0 \
        +set cfg_save_onquit 0 \
        +set cl_mediaroot 2 \
        +set sshot_dir "$shot_dir" \
        +set sshot_format png \
        +set cl_onload console \
        +set cl_confirmquit 0 \
        -condebug "$console" \
        "$@" || { tail -60 "$pass_log" >&2 || true; die "feature-check pass '$name' failed: $pass_log"; }

    [[ -s "$console" ]] || die "feature-check pass '$name' wrote no console log: $console"
    if grep -q 'Host_Error:' "$console"; then
      grep -C 3 'Host_Error:' "$console" >&2 || true
      die "feature-check pass '$name' hit Host_Error: $console"
    fi

    if [[ "$UNAME_S" == Darwin ]]; then
      verify_no_metal_validation_errors "$pass_log"
      grep -q 'q1mtl: init complete backend=metal' "$pass_log" || die "[$name] Metal backend did not initialize: $pass_log"
    else
      grep -q 'q1mtl: init complete backend=null' "$pass_log" || die "[$name] null backend did not initialize: $pass_log"
    fi

    verify_feature_pass_metrics "$name" "$pass_log" "$Q1M_PLATFORM" "$record_file" "$expect_spec" ||
      { tail -60 "$pass_log" >&2 || true; die "feature-check metrics failed for '$name': $pass_log"; }
  }

  local -a feature_passes=()
  start_feature_pass() {
    mkdir -p "$run_dir/$1"
    feature_passes+=("$1")
    start_pass "$1" "$run_dir/$1/result.log" run_feature_pass "$@"
  }

  local base_preamble
  base_preamble=$'r_dynamic 0\nr_lightflicker 0\nr_explosiontype 0\ngl_powerupshells 0\nr_drawparticles 0\ncl_maxfps 30\nshowpause 0\nr_drawhud 0\nscr_viewsize 120\nshow_fps 0\nscr_showram 0\nscr_showturtle 0\ncrosshair 0\nr_drawviewmodel 0\ncon_notifytime 0\nfov 90\ncl_confirmquit 0\nplaydemo q1mtl\ncl_demospeed 0\nwait\nwait\nwait\nwait\nwait\nwait'

  start_feature_pass "direct_base" "" \
    "inplace=0 post=0 max_enc=1.05 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
screenshot base.png
wait
wait
screenshot direct.png
wait
wait
screenshot direct.jpg
wait
wait
screenshot direct.tga
wait
wait
quit" \
    +set vid_framebuffer 0 +set vid_software_palette 0 +set gl_gamma 1 +set gl_contrast 1

  start_feature_pass "direct_brighten" "" \
    "inplace=1 post=0 max_enc=1.05 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
screenshot brighten.png
wait
wait
quit" \
    +set vid_framebuffer 0 +set vid_software_palette 0 +set gl_gamma 1 +set gl_contrast 1.5

  start_feature_pass "gamma_inplace" "" \
    "inplace=1 post=0 max_enc=1.05 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
gl_polyblend 1
gl_hwblend 1
v_cshift 255 32 32 80
wait
wait
wait
screenshot gamma_inplace.png
wait
wait
quit" \
    +set vid_framebuffer 0 +set vid_software_palette 1 +set gl_gamma 1.5 +set gl_contrast 1.3

  start_feature_pass "gamma_fallback" "Q1M_INPLACE_GAMMA=0" \
    "inplace=0 post=1 min_enc=1.80 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
gl_polyblend 1
gl_hwblend 1
v_cshift 255 32 32 80
wait
wait
wait
screenshot gamma_fallback.png
wait
wait
quit" \
    +set vid_framebuffer 0 +set vid_software_palette 1 +set gl_gamma 1.5 +set gl_contrast 1.3

  start_feature_pass "fb_scale" "" \
    "inplace=0 post=1 fb_w=$scaled_up_w fb_h=$scaled_up_h world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
vid_framebuffer_sshotmode 1
wait
wait
screenshot fb_sshot_scaled.png
wait
wait
vid_framebuffer_sshotmode 0
wait
wait
screenshot fb_sshot_win.png
wait
wait
screenshot fb.png
wait
wait
screenshot fb.jpg
wait
wait
screenshot fb.tga
wait
wait
quit" \
    +set vid_framebuffer 1 +set vid_framebuffer_scale 0.5 +set vid_framebuffer_smooth 1

  start_feature_pass "fb_3donly" "" \
    "inplace=0 post=1 fb_w=$scaled_dn_w fb_h=$scaled_dn_h fb_hud=1 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
vid_framebuffer_smooth 1
wait
wait
screenshot fb_3donly_smooth1.png
wait
wait
vid_framebuffer_smooth 0
wait
wait
screenshot fb_3donly_smooth0.png
wait
wait
vid_framebuffer_smooth 1
r_drawhud 1
scr_conspeed 999999
scr_consize 0.5
echo \"Q1MTL 3DONLY NATIVE HUD OVERLAY CHECKER 0123456789 ABCDEFGHIJKLMNOPQRSTUVWXYZ\"
echo \"Q1MTL 3DONLY CRISP CONSOLE GLYPH ROW TWO 9876543210\"
echo \"Q1MTL 3DONLY NATIVE RESOLUTION COMPOSITE ROW THREE\"
echo \"Q1MTL 3DONLY OVERLAY VERIFICATION ROW FOUR\"
wait
wait
wait
wait
screenshot fb_3donly_hud.png
wait
wait
quit" \
    +set vid_framebuffer 2 +set vid_framebuffer_scale 2 +set vid_framebuffer_smooth 1

  start_feature_pass "fb_msaa4" "" \
    "inplace=0 post=1 fb_samples=4 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
screenshot fb_msaa4.png
wait
wait
quit" \
    +set vid_framebuffer 1 +set vid_framebuffer_multisample 4

  start_feature_pass "multiview" "" \
    "inplace=0 post=1 fb_samples=4" \
    "${base_preamble/q1mtl/q1multi}
cl_multiview 2
wait
wait
wait
screenshot multiview.png
wait
wait
quit" \
    +set vid_framebuffer 1 +set vid_framebuffer_multisample 4

  start_feature_pass "fb_hdr" "" \
    "inplace=0 post=1 fb_hdr=1 tonemap=1 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
vid_framebuffer_hdr_tonemap 0
wait
wait
screenshot fb_hdr_raw.png
wait
wait
vid_framebuffer_hdr_tonemap 1
wait
wait
wait
wait
screenshot fb_hdr_tonemap.png
wait
wait
quit" \
    +set vid_framebuffer 1 +set vid_framebuffer_hdr 1 +set vid_framebuffer_hdr_tonemap 0

  start_feature_pass "fb_fxaa2" "" \
    "inplace=0 post=1 fxaa=11 world_outlines=0 world_normals=0" \
    "${base_preamble}
gl_outline 0
screenshot fb_fxaa2.png
wait
wait
quit" \
    +set vid_framebuffer 1 +set vid_framebuffer_fxaa 2

  start_feature_pass "world_outline" "" \
    "inplace=0 post=1 world_outlines=1 world_normals=1" \
    "${base_preamble}
gl_outline 2
gl_outline_scale_world 3
gl_outline_color_world \"255 0 255\"
wait
wait
wait
screenshot world_outline.png
wait
wait
quit" \
    +set vid_framebuffer 1 +set gl_outline 2

  finish_passes
  local name
  for name in $feature_passes; do
    print -r -- "=== feature-check pass: $name ==="
    cat "$run_dir/$name/$name.log"
  done >"$summary_log"

  local p_base="$run_dir/direct_base/shots/base.png"
  verify_image_format "$p_base" png "$w" "$h" "$nonblank_flag"
  verify_image_format "$run_dir/direct_base/shots/direct.png" png "$w" "$h" "$nonblank_flag"
  verify_image_format "$run_dir/direct_base/shots/direct.jpg" jpg "$w" "$h" "$nonblank_flag"
  verify_image_format "$run_dir/direct_base/shots/direct.tga" tga "$w" "$h" "$nonblank_flag"

  local p_brighten="$run_dir/direct_brighten/shots/brighten.png"
  verify_image_format "$p_brighten" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_brighten" --expect-size "${w}x${h}" --diff-from "$p_base" --min-diff-frac 0.30 ||
      die "direct_brighten did not brighten output vs base: $p_brighten"
  fi

  local p_gamma_in="$run_dir/gamma_inplace/shots/gamma_inplace.png"
  verify_image_format "$p_gamma_in" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_gamma_in" --expect-size "${w}x${h}" --diff-from "$p_base" --min-diff-frac 0.30 ||
      die "gamma_inplace did not transform output vs base: $p_gamma_in"
  fi

  local p_gamma_fb="$run_dir/gamma_fallback/shots/gamma_fallback.png"
  verify_image_format "$p_gamma_fb" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_gamma_fb" --expect-size "${w}x${h}" --diff-from "$p_gamma_in" --max-mae 1.0 ||
      die "gamma_fallback vs gamma_inplace MAE <= 1/255 check failed: $p_gamma_fb vs $p_gamma_in"
  fi

  verify_image_format "$run_dir/fb_scale/shots/fb_sshot_scaled.png" png "$scaled_up_w" "$scaled_up_h" "$nonblank_flag"
  verify_image_format "$run_dir/fb_scale/shots/fb_sshot_win.png" png "$w" "$h" "$nonblank_flag"
  verify_image_format "$run_dir/fb_scale/shots/fb.png" png "$w" "$h" "$nonblank_flag"
  verify_image_format "$run_dir/fb_scale/shots/fb.jpg" jpg "$w" "$h" "$nonblank_flag"
  verify_image_format "$run_dir/fb_scale/shots/fb.tga" tga "$w" "$h" "$nonblank_flag"

  local p_3do_s1="$run_dir/fb_3donly/shots/fb_3donly_smooth1.png"
  local p_3do_s0="$run_dir/fb_3donly/shots/fb_3donly_smooth0.png"
  local p_3do_hud="$run_dir/fb_3donly/shots/fb_3donly_hud.png"
  verify_image_format "$p_3do_s1" png "$w" "$h" "$nonblank_flag"
  verify_image_format "$p_3do_s0" png "$w" "$h" "$nonblank_flag"
  verify_image_format "$p_3do_hud" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_3do_s1" --expect-size "${w}x${h}" --diff-from "$p_3do_s0" --min-diff-frac 0.05 ||
      die "fb_3donly smooth=1 vs smooth=0 filtering probe failed: $p_3do_s1 vs $p_3do_s0"
    "$Q1M_BIN/pngcheck" "$p_3do_hud" --expect-size "${w}x${h}" --diff-from "$p_3do_s1" --min-diff-frac 0.15 ||
      die "fb_3donly native HUD overlay did not composite over 3D: $p_3do_hud"
    "$Q1M_BIN/pngcheck" "$p_3do_hud" --expect-size "${w}x${h}" --region-frac 0.02,0.02,0.95,0.48 \
      --nonblank --min-stddev 15 --checker --min-checker-edges 60 --min-checker-contrast 30 ||
      die "fb_3donly native HUD crispness checker probe failed: $p_3do_hud"
  fi

  local p_msaa="$run_dir/fb_msaa4/shots/fb_msaa4.png"
  verify_image_format "$p_msaa" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_msaa" --expect-size "${w}x${h}" --diff-from "$p_base" --min-diff-frac 0.005 ||
      die "fb_msaa4 did not differ from 1x base (MSAA resolve probe): $p_msaa"
  fi

  verify_image_format "$run_dir/multiview/shots/multiview.png" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$run_dir/multiview/shots/multiview.png" --diff-from "$p_msaa" --min-diff-frac 0.1 ||
      die "multiview did not change the single-view image"
  fi

  local p_hdr_raw="$run_dir/fb_hdr/shots/fb_hdr_raw.png"
  local p_hdr_tm="$run_dir/fb_hdr/shots/fb_hdr_tonemap.png"
  verify_image_format "$p_hdr_raw" png "$w" "$h" "$nonblank_flag"
  verify_image_format "$p_hdr_tm" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_hdr_tm" --expect-size "${w}x${h}" --diff-from "$p_hdr_raw" --min-diff-frac 0.30 ||
      die "fb_hdr tonemap=1 did not differ from tonemap=0: $p_hdr_tm vs $p_hdr_raw"
  fi

  local p_fxaa="$run_dir/fb_fxaa2/shots/fb_fxaa2.png"
  verify_image_format "$p_fxaa" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_fxaa" --expect-size "${w}x${h}" --diff-from "$p_base" --min-diff-frac 0.01 ||
      die "fb_fxaa2 did not filter edges vs base: $p_fxaa"
  fi

  local p_wout="$run_dir/world_outline/shots/world_outline.png"
  verify_image_format "$p_wout" png "$w" "$h" "$nonblank_flag"
  if [[ "$UNAME_S" == Darwin ]]; then
    "$Q1M_BIN/pngcheck" "$p_wout" --expect-size "${w}x${h}" --diff-from "$p_base" --min-diff-frac 0.02 ||
      die "world_outline (gl_outline 2) did not draw world geometry edges vs base: $p_wout"
  fi

  say "feature-check passed: all 11 passes verified ($run_dir, $summary_log)"
}

verify_timedemo_run() {
  local label="$1" log_file="$2" con_file="$3" platform="$4" record_file="$5" mode="$6" cap_fps="${7:-0}"
  python3 - "$label" "$log_file" "$con_file" "$platform" "$record_file" "$mode" "$cap_fps" <<'PY'
import json, re, sys

label, log_file, con_file, platform, record_file, mode, cap_fps = (
    sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5], sys.argv[6], int(sys.argv[7])
)
log_txt = open(log_file, errors="replace").read()
con_txt = open(con_file, errors="replace").read()

if re.search(r"Host_Error:", con_txt):
    sys.exit(f"[{label}] Host_Error detected in {con_file}")

if mode == "timedemo":
    td = re.findall(r"(\d+)\s+frames\s+([0-9.]+)\s+seconds\s+([0-9.]+)\s+fps", con_txt)
    if not td:
        sys.exit(f"[{label}] missing timedemo result line in {con_file}")
    td_frames, td_secs, td_fps = int(td[-1][0]), float(td[-1][1]), float(td[-1][2])
    if td_frames <= 0 or td_fps <= 0.0:
        sys.exit(f"[{label}] invalid timedemo result frames={td_frames} fps={td_fps}")
else:
    td_frames = td_secs = td_fps = None
    for cvar, want in (("cl_independentPhysics", "1"), ("cl_physfps", "77"), ("cl_maxfps", str(cap_fps))):
        pat = (
            rf'\b{re.escape(cvar)}\s*:\s*default value is[^\n]*\n\s*current value is\s+"{re.escape(want)}"'
            rf'|"?{re.escape(cvar)}"?\s+is\s+"{re.escape(want)}"'
        )
        if not re.search(pat, con_txt, re.I):
            sys.exit(f"[{label}] expected {cvar} == {want} in {con_file}")

stats_fps = [float(x) for x in re.findall(r"q1mtl: stats frames=\d+ fps=([0-9.]+)", log_txt)]
if not stats_fps:
    sys.exit(f"[{label}] Q1M_STATS did not log in {log_file}")

if platform == "darwin":
    m = re.search(
        r"q1mtl: shutdown complete mode=full backend=metal alloc_bytes=(\d+) presenter_threads=(\d+) "
        r"pso_count=(\d+) pso_after_frame1=(\d+) pso_cvar_rebuild=(\d+) ring_slot_bytes=(\d+) "
        r"frames=(\d+) draws=(\d+) hud_draws=(\d+) world_draws=(\d+) lm_dirty=(\d+) alias_draws=(\d+) "
        r"sprite_draws=(\d+) lm_compute=(\d+).*?present_inplace=(\d+) present_post=(\d+) "
        r"render_encoders=(\d+) enc_per_frame=([0-9.]+)",
        log_txt,
    )
    if not m:
        sys.exit(f"[{label}] missing macOS shutdown metrics line in {log_file}")
    alloc_b, threads, pso_cnt, pso_after, _reb, ring_b, frames, _draws, _hud, world_d, _lmd, _ad, _sd, _lmc, pin, ppost, _renc, enc_pf = (
        int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4)), int(m.group(5)),
        int(m.group(6)), int(m.group(7)), int(m.group(8)), int(m.group(9)), int(m.group(10)),
        int(m.group(11)), int(m.group(12)), int(m.group(13)), int(m.group(14)), int(m.group(15)),
        int(m.group(16)), int(m.group(17)), float(m.group(18)),
    )
    if threads != 0:
        sys.exit(f"[{label}] presenter threads leaked: {threads}")
    if pso_after != 0:
        sys.exit(f"[{label}] pso_after_frame1={pso_after} != 0")
    if ring_b > 4 * 1024 * 1024:
        sys.exit(f"[{label}] ring_slot_bytes={ring_b} > 4 MB")
    if frames <= 0 or world_d <= 0:
        sys.exit(f"[{label}] expected frames>0 and world_draws>0 (frames={frames} world_draws={world_d})")
    if label == "lg":
        instances = re.search(r"alias_instances=(\d+)", log_txt)
        if not instances or int(instances[1]) < frames * 30 or not 0 < _ad < frames * 6:
            sys.exit(f"LG segments missing or unbatched: {_ad} draws in {frames} frames")
        if not 0 < _lmc < frames // 2 or enc_pf != 1.0 or not _sd:
            sys.exit(f"LG lighting or sprites: {_lmc} dispatches, {enc_pf} encoders/frame, {_sd} sprite draws")
    extra = f"alloc_mb={alloc_b / (1024.0 * 1024.0):.2f} present_inplace={pin} present_post={ppost} enc_per_frame={enc_pf:.2f}"
else:
    rec = json.load(open(record_file))
    if rec.get("pso_after_frame1", 1) != 0:
        sys.exit(f"[{label}] pso_after_frame1 != 0 in {rec}")
    if rec.get("ring_violations", 1) != 0 or rec.get("draw_violations", 1) != 0:
        sys.exit(f"[{label}] violations != 0 in {rec}")
    if rec.get("ring_slot_bytes", 0) > 4 * 1024 * 1024:
        sys.exit(f"[{label}] ring_slot_bytes > 4 MB in {rec}")
    frames = int(rec.get("frames", 0))
    world_d = int(rec.get("world_draws", 0))
    if frames <= 0 or world_d <= 0:
        sys.exit(f"[{label}] expected frames>0 and world_draws>0 in {rec}")
    ctx_m = re.search(
        r"q1mtl: context destroyed backend=null active_textures=(\d+) active_buffers=(\d+) active_vaos=(\d+) active_fb_textures=(\d+)",
        log_txt,
    )
    if not ctx_m or tuple(int(x) for x in ctx_m.groups()) != (0, 0, 0, 0):
        sys.exit(f"[{label}] Linux null teardown leaked resources in {log_file}")
    pso_cnt = int(rec.get("pso_count", 0))
    extra = f"present_inplace={rec.get('present_inplace', 0)} enc_per_frame={rec.get('enc_per_frame', 0.0):.2f}"

if mode == "fps_cap" and cap_fps > 0:
    steady = stats_fps[1:] if len(stats_fps) >= 2 else stats_fps
    max_obs = max(steady)
    if max_obs > cap_fps * 1.5 + 30.0:
        sys.exit(f"[{label}] cl_maxfps {cap_fps} cap not enforced (observed steady stats fps={max_obs:.1f})")

if mode == "timedemo":
    print(f"timedemo [{label}] OK ({platform}): {td_frames} frames {td_secs:.1f}s {td_fps:.1f} fps | frames={frames} world_draws={world_d} pso={pso_cnt} pso_after_frame1=0 {extra}")
else:
    steady = stats_fps[1:] if len(stats_fps) >= 2 else stats_fps
    print(f"fps-check [{label}] OK ({platform}): cl_maxfps={cap_fps} cl_independentPhysics=1 cl_physfps=77 stats_fps={steady[-1]:.1f} frames={frames} pso_after_frame1=0 {extra}")
PY
}

cmd_timedemo() {
  local demo="${1:-}"
  need_built
  acquire_lock
  no_game

  local size="${Q1M_TIMEDEMO_SIZE:-640x480}"
  [[ "$size" == <->x<-> ]] || die "Q1M_TIMEDEMO_SIZE must be WIDTHxHEIGHT: '$size'"
  local w="${size%x*}" h="${size#*x}"
  local run_dir="$Q1M_OFFSCREEN_DIR/timedemo"
  local basedir="" home_dir="$run_dir/home"
  local td_log="$LOGS/q1-metal-timedemo.log"
  local td_con="$run_dir/timedemo-con.log"
  local trace_file="$run_dir/q1m-timedemo-flip.trace"
  local record_file="$run_dir/q1m-timedemo-record.json"

  rm -rf "$run_dir"
  mkdir -p "$run_dir" "$LOGS"

  if [[ "${Q1M_NQUAKE:-0}" == "1" ]]; then
    local src_dir
    src_dir=$(resolve_game_dir)
    basedir="$run_dir/nquake-data"
    copy_tree_ro "$src_dir" "$basedir"
    demo="${demo:-matchinfo/demos/4on4_fs_vs_la_e1m2.mvd}"
  else
    basedir="$run_dir/fixture"
    prepare_minimal_fixture "$basedir"
    demo="${demo:-q1mtl}"
  fi

  Q1M_STATS="${Q1M_STATS:-50}" \
    Q1M_PRESENT="${Q1M_PRESENT:-tear}" \
    Q1M_FLIP_TRACE="$trace_file" \
    Q1M_RECORD="$record_file" \
    Q1M_EXEC_ON_FRAME1="cl_confirmquit 0; cl_maxfps 0; cl_independentPhysics 1; cl_physfps 0; tp_triggers 1; tp_forceTriggers 1; demo_benchmarkdumps 0; alias f_demoend quit; timedemo $demo" \
    run_offscreen 240 "$basedir" "$home_dir" "$td_log" \
      -nosound \
      +set vid_fullscreen 0 \
      +set vid_win_width "$w" \
      +set vid_win_height "$h" \
      +set vid_hwgammacontrol 0 \
      +set cfg_save_onquit 0 \
      +set cl_onload console \
      +set cl_confirmquit 0 \
      -condebug "$td_con"

  if [[ "$UNAME_S" == Darwin ]]; then
    verify_no_metal_validation_errors "$td_log"
    grep -q 'q1mtl: init complete backend=metal' "$td_log" || die "Metal backend did not initialize: $td_log"
  else
    grep -q 'q1mtl: init complete backend=null' "$td_log" || die "null backend did not initialize: $td_log"
  fi
  verify_timedemo_run "uncapped" "$td_log" "$td_con" "$Q1M_PLATFORM" "$record_file" "timedemo" 0 ||
    { tail -40 "$td_log" >&2 || true; tail -30 "$td_con" >&2 || true; die "timedemo verification failed: $td_log"; }

  if [[ "$UNAME_S" == Darwin && "${Q1M_NQUAKE:-0}" != 1 ]]; then
    local lg_log="$run_dir/lg.log" lg_con="$run_dir/lg.con"
    Q1M_STATS=100 \
      Q1M_EXEC_ON_FRAME1="cl_confirmquit 0; cl_maxfps 0; tp_triggers 1; tp_forceTriggers 1; demo_benchmarkdumps 0; alias f_demoend quit; r_dynamic 2; timedemo q1lg" \
      run_offscreen 90 "$basedir" "$home_dir" "$lg_log" \
        -nosound +set vid_fullscreen 0 +set vid_win_width "$w" +set vid_win_height "$h" \
        +set vid_hwgammacontrol 0 +set cfg_save_onquit 0 +set cl_onload console -condebug "$lg_con"
    verify_no_metal_validation_errors "$lg_log"
    verify_timedemo_run lg "$lg_log" "$lg_con" darwin "" timedemo || die "LG regression: $lg_log"
  fi

  [[ -s "$trace_file" ]] || die "Q1M_FLIP_TRACE was not written at $trace_file"
  local swap_count
  swap_count=$(grep -c '^S ' "$trace_file" || true)
  if (( swap_count >= 100 )); then
    python3 "$SHARED/applauncher/flipread.py" --window 25 "$trace_file" || die "../shared/applauncher/flipread.py failed on $trace_file"
  fi

  if [[ "${Q1M_TIMEDEMO_FPS_CHECKS:-1}" == "1" ]]; then
    local cap
    if [[ "${Q1M_NQUAKE:-0}" != 1 ]]; then
      print -r -- 'cl_maxfps "308"' >>"$basedir/qw/autoexec.cfg"
    fi
    fps_check() {
      local cap="$1"
      local cap_dir="$run_dir/fps-$cap"
      local cap_log="$cap_dir/q1-metal-fps-$cap.log"
      local cap_con="$cap_dir/con.log"
      local cap_rec="$cap_dir/record.json"
      if [[ "${Q1M_NQUAKE:-0}" != 1 ]]; then
        cp -R "$basedir" "$cap_dir/fixture"
        basedir="$cap_dir/fixture"
      fi
      Q1M_STATS=30 \
        Q1M_PRESENT="${Q1M_PRESENT:-tear}" \
        Q1M_MAX_FRAMES=90 \
        Q1M_RECORD="$cap_rec" \
        Q1M_EXEC_ON_FRAME1="cl_confirmquit 0; cl_independentPhysics 1; cl_physfps 77; cl_independentPhysics; cl_physfps; cl_maxfps; playdemo $demo" \
        run_offscreen 90 "$basedir" "$cap_dir/home" "$cap_log" \
          -nosound \
          +set vid_fullscreen 0 \
          +set vid_win_width "$w" \
          +set vid_win_height "$h" \
          +set vid_hwgammacontrol 0 \
          +set cfg_save_onquit 0 \
          +set cl_onload console \
          +set cl_confirmquit 0 \
          +cl_maxfps "$cap" -condebug "$cap_con"
      if [[ "$UNAME_S" == Darwin ]]; then
        verify_no_metal_validation_errors "$cap_log"
      fi
      verify_timedemo_run "maxfps_$cap" "$cap_log" "$cap_con" "$Q1M_PLATFORM" "$cap_rec" "fps_cap" "$cap" ||
        { tail -40 "$cap_log" >&2 || true; tail -30 "$cap_con" >&2 || true; die "cl_maxfps $cap / cl_independentPhysics config check failed: $cap_log"; }
    }
    for cap in 154 231 308 0; do
      mkdir -p "$run_dir/fps-$cap"
      start_pass "maxfps_$cap" "$run_dir/fps-$cap/result.log" fps_check "$cap"
    done
    finish_passes
  fi

  say "timedemo ($demo, $size) + cl_maxfps 154/231/308/0 cap & cl_independentPhysics/cl_physfps config checks passed ($td_log)"
}

cmd_parity() {
  local pngcheck_bin="${Q1M_PNGCHECK:-$Q1M_BIN/pngcheck}"
  local min_psnr="${Q1M_PARITY_MIN_PSNR:-30}"
  local min_corr="${Q1M_PARITY_MIN_CORR:-0.90}"
  local max_mae="${Q1M_PARITY_MAX_MAE:-}"

  if [[ "${1:-}" == "--compare" ]]; then
    local img_a="${2:-}" img_b="${3:-}"
    [[ -n "$img_a" && -n "$img_b" ]] || die "usage: scripts/q1-metal.zsh parity --compare <mtl.png> <glmt.png>"
    [[ -x "$pngcheck_bin" ]] || die "pngcheck missing at $pngcheck_bin (run scripts/q1-metal.zsh build)"
    [[ -s "$img_a" && -s "$img_b" ]] || die "parity images missing: $img_a / $img_b"
    "$pngcheck_bin" "$img_b" --nonblank --min-mean 20 --min-stddev 10 --min-unique 8 >/dev/null ||
      die "parity reference image is blank or flat: $img_b"
    local -a args=("$img_a" --nonblank --min-mean 20 --min-stddev 10 --min-unique 8 --diff-from "$img_b" --min-psnr "$min_psnr" --min-corr "$min_corr")
    [[ -z "$max_mae" ]] || args+=(--max-mae "$max_mae")
    "$pngcheck_bin" "${args[@]}" || die "parity check failed ($img_a vs $img_b)"
    return 0
  fi

  local demo="${1:-q1mtl}"
  local size="${Q1M_PARITY_SIZE:-1280x720}"
  [[ "$size" == <->x<-> ]] || die "Q1M_PARITY_SIZE must be WIDTHxHEIGHT: '$size'"
  local w="${size%x*}" h="${size#*x}"

  local mtl_bin="${Q1M_PARITY_MTL_BIN:-}"
  if [[ -z "$mtl_bin" ]]; then
    if [[ -x "$Q1M_APP/Contents/MacOS/$Q1M_EXE_NAME" ]]; then
      mtl_bin="$Q1M_APP/Contents/MacOS/$Q1M_EXE_NAME"
    else
      mtl_bin="$Q1M_BIN/$Q1M_EXE_NAME"
    fi
  fi
  local glmt_app="${Q1M_GLMT_APP:-$WORK/q1/ezQuake.app}"
  local glmt_bin="${Q1M_GLMT_BIN:-$glmt_app/Contents/MacOS/ezQuake}"

  [[ -x "$pngcheck_bin" ]] || die "pngcheck missing at $pngcheck_bin (run scripts/q1-metal.zsh build)"
  [[ -x "$mtl_bin" ]] || die "q1mtl binary missing at $mtl_bin (run scripts/q1-metal.zsh build or install)"
  [[ -x "$glmt_bin" ]] || die "glmt reference binary missing at $glmt_bin (set Q1M_GLMT_APP or Q1M_GLMT_BIN, or build via scripts/q1.zsh build)"

  acquire_lock
  no_game

  local run_dir="$Q1M_OFFSCREEN_DIR/parity"
  local mtl_dir="$run_dir/mtl" glmt_dir="$run_dir/glmt"
  local mtl_shot="$mtl_dir/shots/q1m_parity.png"
  local glmt_shot="$glmt_dir/shots/q1m_parity.png"
  local mtl_log="$LOGS/q1-metal-parity-mtl.log"
  local glmt_log="$LOGS/q1-metal-parity-glmt.log"
  local glmt_drv="$LOGS/q1-metal-parity-glmt-driver.log"
  local mtl_lib=""
  if [[ -f "${mtl_bin:h}/../Resources/q1mtl.metallib" ]]; then
    mtl_lib="${mtl_bin:h}/../Resources/q1mtl.metallib"
  elif [[ -f "$Q1M_BIN/q1mtl.metallib" ]]; then
    mtl_lib="$Q1M_BIN/q1mtl.metallib"
  fi

  local glmt_sha_before glmt_lib_before="" glmt_lib="${glmt_bin:h}/libglmt.dylib"
  glmt_sha_before=$(sha256_of "$glmt_bin")
  [[ ! -f "$glmt_lib" ]] || glmt_lib_before=$(sha256_of "$glmt_lib")

  rm -rf "$run_dir"
  mkdir -p "$mtl_dir/shots" "$mtl_dir/home" "$glmt_dir/shots" "$glmt_dir/home" "$LOGS"

  if [[ "${Q1M_NQUAKE:-0}" == "1" ]]; then
    local src_dir
    src_dir=$(resolve_game_dir)
    copy_tree_ro "$src_dir" "$mtl_dir/fixture"
    copy_tree_ro "$src_dir" "$glmt_dir/fixture"
  else
    [[ -x "$Q1M_BIN/mkq1fixture" ]] || die "mkq1fixture missing at $Q1M_BIN/mkq1fixture (run scripts/q1-metal.zsh build)"
    prepare_minimal_fixture "$mtl_dir/fixture"
    prepare_minimal_fixture "$glmt_dir/fixture"
  fi

  local parity_cfg
  parity_cfg=$'vid_software_palette 0\nvid_framebuffer 0\nvid_hwgammacontrol 0\ngl_gamma 1\ngl_contrast 1\ngl_outline 0\ngl_powerupshells 0\ngl_caustics 0\nr_fastsky 1\nr_fastturb 1\nr_dynamic 0\nr_lightflicker 0\nr_explosiontype 0\nr_drawparticles 0\nr_drawhud 0\nshow_fps 0\nshowpause 0\nscr_showram 0\nscr_showturtle 0\ncrosshair 0\nr_drawviewmodel 0\ncon_notifytime 0\nfov 90\ncl_maxfps 30\ncl_confirmquit 0\ntp_triggers 1\ntp_forceTriggers 1\nalias q1w10 "wait;wait;wait;wait;wait;wait;wait;wait;wait;wait"\nalias f_newmap "q1w10; demo_jump 0:02; cl_demospeed 0; q1w10; screenshot q1m_parity.png; wait;wait;wait;wait; quit"\nplaydemo '"$demo"$'\n'
  print -r -- "$parity_cfg" >"$mtl_dir/fixture/id1/q1m_parity.cfg"
  print -r -- "$parity_cfg" >"$glmt_dir/fixture/id1/q1m_parity.cfg"

  local -a mtl_env=(
    HOME="$mtl_dir/home"
    SDL_VIDEODRIVER=dummy
    SDL_AUDIODRIVER=dummy
    Q1M_OFFSCREEN=1
    Q1M_PRESENT=tear
    Q1M_STATS=100
  )
  [[ -z "$mtl_lib" ]] || mtl_env+=(Q1M_METALLIB="$mtl_lib")
  [[ "$UNAME_S" != Darwin ]] || mtl_env+=(MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-${Q1M_DEBUG_LAYER:-1}}")

  say "parity: rendering off-screen frame ($size, $demo) on q1mtl"
  env "${mtl_env[@]}" ${Q1M_NICE[@]} python3 -c \
    'import subprocess, sys; sys.exit(subprocess.run(sys.argv[2:], timeout=int(sys.argv[1])).returncode)' \
    120 "$mtl_bin" -basedir "$mtl_dir/fixture" -nosound \
    +set vid_fullscreen 0 +set vid_win_width "$w" +set vid_win_height "$h" \
    +set vid_hwgammacontrol 0 +set cfg_save_onquit 0 \
    +set cl_mediaroot 2 +set sshot_dir "$mtl_dir/shots" +set sshot_format png \
    +set cl_onload console +set cl_confirmquit 0 +exec q1m_parity.cfg \
    >"$mtl_log" 2>&1 || { tail -40 "$mtl_log" >&2 || true; die "q1mtl parity render failed: $mtl_log"; }

  if [[ "$UNAME_S" == Darwin && -z "${Q1M_PARITY_MTL_BIN:-}" ]]; then
    verify_no_metal_validation_errors "$mtl_log"
  fi

  local -a glmt_env=(
    HOME="$glmt_dir/home"
    SDL_VIDEODRIVER=dummy
    SDL_AUDIODRIVER=dummy
    GLMT_SDL_OFFSCREEN=1
    GLMT_PRESENT=tear
    GLMT_PROGRAM=ezquake
    GLMT_STATS=100
    GLMT_LOG="$glmt_drv"
  )

  say "parity: rendering off-screen frame ($size, $demo) on glmt reference"
  env "${glmt_env[@]}" ${Q1M_NICE[@]} python3 -c \
    'import subprocess, sys; sys.exit(subprocess.run(sys.argv[2:], timeout=int(sys.argv[1])).returncode)' \
    120 "$glmt_bin" -basedir "$glmt_dir/fixture" -nosound \
    +set vid_fullscreen 0 +set vid_win_width "$w" +set vid_win_height "$h" \
    +set vid_hwgammacontrol 0 +set cfg_save_onquit 0 \
    +set cl_mediaroot 2 +set sshot_dir "$glmt_dir/shots" +set sshot_format png \
    +set cl_onload console +set cl_confirmquit 0 +exec q1m_parity.cfg \
    >"$glmt_log" 2>&1 || { tail -40 "$glmt_log" >&2 || true; die "glmt parity render failed: $glmt_log"; }

  local glmt_sha_after glmt_lib_after=""
  glmt_sha_after=$(sha256_of "$glmt_bin")
  [[ ! -f "$glmt_lib" ]] || glmt_lib_after=$(sha256_of "$glmt_lib")
  [[ "$glmt_sha_before" == "$glmt_sha_after" && "$glmt_lib_before" == "$glmt_lib_after" ]] ||
    die "glmt reference app binary changed unexpectedly during parity check!"

  [[ -s "$mtl_shot" ]] || die "q1mtl parity screenshot missing: $mtl_shot ($mtl_log)"
  [[ -s "$glmt_shot" ]] || die "glmt parity screenshot missing: $glmt_shot ($glmt_log)"

  "$pngcheck_bin" "$glmt_shot" --expect-size "${w}x${h}" --nonblank --min-mean 20 --min-stddev 10 --min-unique 8 >/dev/null ||
    die "glmt parity screenshot is blank or flat: $glmt_shot ($glmt_log)"
  local -a check_args=("$mtl_shot" --expect-size "${w}x${h}" --nonblank --min-mean 20 --min-stddev 10 --min-unique 8 --diff-from "$glmt_shot" --min-psnr "$min_psnr" --min-corr "$min_corr")
  [[ -z "$max_mae" ]] || check_args+=(--max-mae "$max_mae")
  "$pngcheck_bin" "${check_args[@]}" || die "parity check failed ($mtl_shot vs $glmt_shot)"
  say "parity passed ($size, $demo; q1mtl=$mtl_shot vs glmt=$glmt_shot)"
}

daily_check() {
  local stamp=${1:-} prog=${2:-}
  local -i now mtime=0 limit=${APPLAUNCHER_DAILY_SECONDS:-15}
  [[ -z "${APPLAUNCHER_NO_DAILY:-}" ]] || return 0
  [[ -n "$stamp" && -n "$prog" && -x "$prog" ]] || return 0
  (( limit > 0 && limit < 15 )) || limit=15
  zmodload zsh/datetime 2>/dev/null || true
  now=${EPOCHSECONDS:-$(date +%s)}
  if [[ -z "${APPLAUNCHER_DAILY_NOW:-}" && -f "$stamp" ]]; then
    mtime=$(file_mtime "$stamp")
    if (( mtime <= now && now - mtime < 86400 )); then
      return 0
    fi
  fi
  mkdir -p "${stamp:h}" 2>/dev/null || return 0
  touch "$stamp" 2>/dev/null || return 0
  (
    local pid i
    nice -n 19 "$prog" --check-updates </dev/null >/dev/null 2>&1 &
    pid=$!
    for (( i = 0; i < limit * 10; i++ )); do
      kill -0 $pid 2>/dev/null || exit 0
      sleep 0.1
    done
    kill -9 $pid 2>/dev/null || true
    wait $pid 2>/dev/null || true
  ) </dev/null >/dev/null 2>&1 &!
}

collect_player_names() {
  setopt local_options extended_glob
  local -a cfgs=(
    "$Q1M_GAME"/ezquake/configs/*.(#i)cfg(N.)
    "$Q1M_GAME"/qw/*.(#i)cfg(N.)
    "$Q1M_HOME"/**/*.(#i)cfg(N.) "$Q1M_PLAYER"/sp/profiles/**/*.(#i)cfg(N.) "$LOGS"/q1-metal-sp.log(N.)
  )
  (( $#cfgs > 0 )) || return 0
  LC_ALL=C awk '
    function add(rest,    l) {
      gsub(/&c[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]/, "", rest)
      gsub(/&r/, "", rest)
      gsub(/\^[0-9A-Za-z]/, "", rest)
      gsub(/^[ \t]+|[ \t]+$/, "", rest)
      l = tolower(rest)
      if (length(rest) >= 2 && l !~ /^(player|unnamed|unnamedplayer|unnamed_player|admin|user|users|guest|test|quake|ezquake|metal|native|default|bot|spec|spectator)$/) {
        print length(rest) "\t" rest
      }
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (FILENAME ~ /\/q1-metal-sp\.log$/) {
        rest = line
        if (sub(/ entered the game$/, "", rest) || sub(/ renamed to .*$/, "", rest)) add(rest)
        if (sub(/^.* renamed to /, "", line)) add(line)
        next
      }
      if (match(line, /^[ \t]*(seta?[ \t]+)?(_cl_)?name[ \t]+/)) {
        rest = substr(line, RSTART + RLENGTH)
        if (substr(rest, 1, 1) == "\"") {
          sub(/^"/, "", rest)
          sub(/".*$/, "", rest)
        } else {
          sub(/[ \t;].*$/, "", rest)
        }
        add(rest)
      }
    }' "${cfgs[@]}" 2>/dev/null | sort -rn | cut -f2- | uniq
}

collect_redact() {
  local hosts_long=$1 hosts_short=$2 users_file=$3 full_name=$4 players_long=$5 players_short=$6 drop_chat=${7:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q1M_R_HOME="$hpath" Q1M_R_FULLNAME="$full_name" \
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
    function rep_path(s, w, r, sep,    ls, lw, res, p, n, after) {
      if (w == "") return s
      ls = tolower(s); lw = tolower(w); n = length(lw); res = ""
      while ((p = index(ls, lw)) > 0) {
        after = substr(ls, p + n, 1)
        if (after == "" || after == sep || after ~ /[ \t"\047<>:,;)}\]]/)
          res = res substr(s, 1, p - 1) r
        else
          res = res substr(s, 1, p - 1 + n)
        s = substr(s, p + n); ls = substr(ls, p + n)
      }
      return res s
    }
    function is_player_chat(s,    ls, i, lw, n) {
      ls = tolower(s)
      sub(/^[ \t]+/, "", ls)
      for (i = 1; i <= npl; i++) {
        lw = tolower(plit[i]); n = length(lw)
        if (substr(ls, 1, n) == lw && substr(ls, n + 1, 1) == ":" && substr(ls, n + 2, 1) ~ /[ \t]/) return 1
      }
      for (i = 1; i <= nps; i++) {
        lw = tolower(psh[i]); n = length(lw)
        if (substr(ls, 1, n) == lw && substr(ls, n + 1, 1) == ":" && substr(ls, n + 2, 1) ~ /[ \t]/) return 1
      }
      return 0
    }
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/ || s ~ /\003/) return 1
      if (s ~ /\^7(\^[0-9A-Za-z])?[ \t]*:[ \t]/) return 1
      if (s ~ /^[ \t]*(\^[0-9A-Za-z])?\([^)]+\)([ \t]*(\([^)]+\)|\[[^]]+\]))?[ \t]*(\^[0-9A-Za-z])?:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team|mm1|mm2)[ \t]+/) return 1
      if (ls ~ /^player: / || is_player_chat(s)) return 1
      return 0
    }
    function secrets(s,    ls, res, p, q, matched) {
      ls = tolower(s); res = ""
      while (match(ls, secret_key)) {
        p = RSTART + RLENGTH - 1
        q = substr(s, p, 1)
        res = res substr(s, 1, p); s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (match(ls, /^(bearer|basic)[ \t]+/)) {
          res = res substr(s, 1, RLENGTH)
          s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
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
    function bearer_tokens(s,    ls, res, p) {
      ls = tolower(s); res = ""
      while (match(ls, /(^|[ \t:])bearer[ \t]+/)) {
        p = RSTART + RLENGTH - 1
        res = res substr(s, 1, p); s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (match(s, /^[^ \t"\047,;]+/)) {
          res = res "REDACTED"; s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
      }
      return res s
    }
    function qsecrets(s,    ls, res, p) {
      ls = tolower(s); res = ""
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(rcon_password|rconpassword|g_password|team_password|spectator_password|password|token|cl_cdkey|cdkey|cl_guid|user_key)[ \t]+/)) {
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
    function infosecrets(s,    ls, res, p) {
      ls = tolower(s); res = ""
      while (match(ls, /\\(password|g_password|rcon_password|rconpassword|team_password|spectator_password|token|cl_cdkey|cdkey|cl_guid|user_key)\\/)) {
        p = RSTART + RLENGTH - 1
        res = res substr(s, 1, p); s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (match(s, /^[^\\"\r\n]+/)) {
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
      secret_key = "(password|rcon_password|rconpassword|g_password|team_password|spectator_password|passwd|pwd|token|ticket|session|secret|" \
        "authorization|api_key|apikey|cl_cdkey|cdkey|cl_guid|user_key|crashreporterkey|deviceidentifierforvendor|bootsessionuuid|sleepwakeuuid)[\"\047]?[ \t]*[:=][ \t]*[\"\047]?"
      secret_value = "^[^\"\047&,; \t}]+"
      u_pfx = "/Users/"; h_pfx = "/home/"
      u_rep = "/Users/<user>"
      ue_pfx = "\\\\/Users\\\\/"; he_pfx = "\\\\/home\\\\/"
      ue_rep = "\\/Users\\/<user>"
      home = ENVIRON["Q1M_R_HOME"]
      fullname = ENVIRON["Q1M_R_FULLNAME"]
      split("admin user users mac test game guest root home apple steam shared quake ezquake metal native", w, " ")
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
        s = rep_path(s, home, u_rep, "/")
        hesc = home; gsub(/\//, "\\/", hesc)
        if (hesc != home) s = rep_path(s, hesc, ue_rep, "\\")
      }
      gsub(u_pfx "[^/ \"\047<>:]+", u_rep, s)
      gsub(h_pfx "[^/ \"\047<>:]+", u_rep, s)
      gsub(ue_pfx "[^\\\\/ \"\047<>:]+", ue_rep, s)
      gsub(he_pfx "[^\\\\/ \"\047<>:]+", ue_rep, s)
      for (i = 1; i <= nu; i++) {
        if (length(users[i]) >= 2 && !(tolower(users[i]) in common)) s = rep(s, users[i], "<user>", 1)
      }
      if (length(fullname) >= 3) s = rep(s, fullname, "<name>", 1)
      for (i = 1; i <= npl; i++) s = rep(s, plit[i], "PLAYER", 0)
      for (i = 1; i <= nps; i++) s = rep(s, psh[i], "PLAYER", 1)
      for (i = 1; i <= nl; i++) s = rep(s, lit[i], "<host>", 0)
      for (i = 1; i <= ns; i++) s = rep(s, sh[i], "<host>", 1)
      gsub(/7656119[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/, "STEAMID", s)
      gsub(/\[U:1:[0-9]+\]/, "[U:1:STEAMID]", s)
      gsub(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)?/, "REDACTED", s)
      s = secrets(s)
      s = bearer_tokens(s)
      s = qsecrets(s)
      s = infosecrets(s)
      gsub(/[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z][A-Za-z]+/, "EMAIL", s)
      gsub(/[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]/, "MAC-ADDRESS", s)
      s = ipv4(s)
      s = ipv6(s)
      print s
    }'
}

collect_leak_check() {
  local file=$1 hosts_long=$2 hosts_short=$3 users_file=$4 full_name=$5 players_long=$6 players_short=$7 check_chat=${8:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q1M_R_HOME="$hpath" Q1M_R_FULLNAME="$full_name" \
  LC_ALL=C awk -v hlong="$hosts_long" -v hshort="$hosts_short" -v ufile="$users_file" \
      -v plong="$players_long" -v pshort="$players_short" -v chkchat="$check_chat" '
    function is_player_chat(s,    ls, i, lw, n) {
      ls = tolower(s)
      sub(/^[ \t]+/, "", ls)
      for (i = 1; i <= npl; i++) {
        lw = tolower(plit[i]); n = length(lw)
        if (substr(ls, 1, n) == lw && substr(ls, n + 1, 1) == ":" && substr(ls, n + 2, 1) ~ /[ \t]/) return 1
      }
      for (i = 1; i <= nps; i++) {
        lw = tolower(psh[i]); n = length(lw)
        if (substr(ls, 1, n) == lw && substr(ls, n + 1, 1) == ":" && substr(ls, n + 2, 1) ~ /[ \t]/) return 1
      }
      return 0
    }
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/ || s ~ /\003/) return 1
      if (s ~ /\^7(\^[0-9A-Za-z])?[ \t]*:[ \t]/) return 1
      if (s ~ /^[ \t]*(\^[0-9A-Za-z])?\([^)]+\)([ \t]*(\([^)]+\)|\[[^]]+\]))?[ \t]*(\^[0-9A-Za-z])?:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team|mm1|mm2)[ \t]+/) return 1
      if (ls ~ /^player: / || is_player_chat(s)) return 1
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
      while (match(ls, /(password|rcon_password|rconpassword|g_password|team_password|spectator_password|token|authorization|api_key|apikey|cl_cdkey|cdkey|cl_guid|user_key)["\047]?[ \t]*[:=][ \t]*["\047]?/)) {
        p = RSTART + RLENGTH - 1
        q = substr(s, p, 1)
        s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (match(ls, /^(bearer|basic)[ \t]+/)) {
          s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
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
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(rcon_password|rconpassword|g_password|team_password|spectator_password|password|token|cl_cdkey|cdkey|cl_guid|user_key)[ \t]+/)) {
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
    function has_unredacted_infosecret(s,    ls, p, v) {
      ls = tolower(s)
      while (match(ls, /\\(password|g_password|rcon_password|rconpassword|team_password|spectator_password|token|cl_cdkey|cdkey|cl_guid|user_key)\\/)) {
        p = RSTART + RLENGTH - 1
        s = substr(s, p + 1); ls = substr(ls, p + 1)
        if (match(s, /^[^\\"\r\n]+/)) {
          v = substr(s, 1, RLENGTH)
          if (v != "REDACTED") return 1
          s = substr(s, RLENGTH + 1); ls = substr(ls, RLENGTH + 1)
        }
      }
      return 0
    }
    BEGIN {
      home = ENVIRON["Q1M_R_HOME"]
      fullname = ENVIRON["Q1M_R_FULLNAME"]
      split("admin user users mac test game guest root home apple steam shared quake ezquake metal native", w, " ")
      for (i in w) common[w[i]] = 1
      nu = 0; while ((getline l < ufile) > 0) if (l != "") users[++nu] = l
      nl = 0; while ((getline l < hlong) > 0) if (l != "") lit[++nl] = l
      ns = 0; while ((getline l < hshort) > 0) if (l != "") sh[++ns] = l
      npl = 0; while ((getline l < plong) > 0) if (l != "") plit[++npl] = l
      nps = 0; while ((getline l < pshort) > 0) if (l != "") psh[++nps] = l
      leaked = 0
    }
    {
      s = $0
      if (home != "" && home != "/" && home != "/Users/<user>") {
        if (index(s, home) > 0) { leaked = 1; exit 1 }
        hesc = home; gsub(/\//, "\\/", hesc)
        if (hesc != home && index(s, hesc) > 0) { leaked = 1; exit 1 }
      }
      s2 = s
      gsub(/\/Users\/<user>/, "", s2)
      if (s2 ~ /\/Users\/[^ \t"\047:]/ || s2 ~ /\/home\/[^ \t"\047:]/) { leaked = 1; exit 1 }
      clean = s
      gsub(/<host>|<name>|<user>|PLAYER|STEAMID|REDACTED|EMAIL|MAC-ADDRESS|IP/, "", clean)
      lclean = tolower(clean)
      for (i = 1; i <= nu; i++) {
        if (length(users[i]) >= 2 && !(tolower(users[i]) in common) && has_word(clean, users[i])) { leaked = 1; exit 1 }
      }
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
      if (has_unredacted_infosecret(s)) { leaked = 1; exit 1 }
      if (tolower(s) ~ /(^|[ \t:])bearer[ \t]+/ && s !~ /[Bb][Ee][Aa][Rr][Ee][Rr][ \t]+REDACTED([ \t"\047,;]|$)/) { leaked = 1; exit 1 }
      if (has_ipv4(s)) { leaked = 1; exit 1 }
      if (has_ipv6(s)) { leaked = 1; exit 1 }
      if (chkchat && is_chat(s)) { leaked = 1; exit 1 }
    }
    END { exit leaked }' "$file"
}

collect_add_log() {
  local src=$1 dest_file=$2 max_bytes=$3 hdr_lines=$4 hosts_long=$5 hosts_short=$6 users_file=$7 full_name=$8 players_long=$9 players_short=${10} drop_chat=${11:-0}
  local sz
  [[ -f "$src" ]] || return 0
  mkdir -p "${dest_file:h}"
  sz=$(file_size "$src")
  if (( sz > max_bytes )); then
    {
      if (( hdr_lines > 0 )); then
        head -n "$hdr_lines" "$src" || true
        print -r -- "[Quake Native: trimmed to header + last $((max_bytes / 1000000)) MB of ${src:t}]"
      else
        print -r -- "[Quake Native: only the last $((max_bytes / 1000000)) MB of ${src:t}]"
      fi
      tail -c "$max_bytes" "$src" | LC_ALL=C awk 'NR > 1'
    } | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$drop_chat" >"$dest_file"
  else
    collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$drop_chat" <"$src" >"$dest_file"
  fi
}

cmd_collect_logs() {
  setopt localtraps
  local arg="${1:-}"
  local name="Quake-Native-logs-$(date +%Y-%m-%d-%H%M)"
  local work
  work=$(mktemp -d "${TMPDIR:-/tmp}/q1m-collect.XXXXXX") || die "could not create temporary directory"
  trap "rm -rf -- ${(q)work}" EXIT
  trap "rm -rf -- ${(q)work}; exit 130" INT
  trap "rm -rf -- ${(q)work}; exit 143" TERM

  local out="$work/$name"
  mkdir -p "$out/logs"

  local skip_sys="${Q1M_COLLECT_SKIP_SYS:-0}"
  local cur_user="${Q1M_COLLECT_USER:-${USER:-}}"
  local id_user
  id_user=$(id -un 2>/dev/null || true)
  local full_name="${Q1M_COLLECT_FULLNAME:-}"
  if [[ -z "$full_name" && "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
    full_name=$(id -F 2>/dev/null || true)
  fi

  local users_file="$work/users" hosts_long="$work/hosts-long" hosts_short="$work/hosts-short"
  local players_long="$work/players-long" players_short="$work/players-short"
  {
    [[ -z "$cur_user" ]] || print -r -- "$cur_user"
    [[ -z "$id_user" ]] || print -r -- "$id_user"
  } | sort -u >"$users_file"

  collect_player_names >"$work/players"
  LC_ALL=C awk 'length($0) >= 4' "$work/players" >"$players_long"
  LC_ALL=C awk 'length($0) < 4' "$work/players" >"$players_short"

  {
    [[ -z "${Q1M_COLLECT_HOSTNAME:-}" ]] || print -r -- "$Q1M_COLLECT_HOSTNAME"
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
    l !~ /^(admin|user|users|test|game|guest|root|home|apple|steam|shared|quake|ezquake|metal|native)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq >"$work/hosts"
  LC_ALL=C awk 'length($0) >= 4' "$work/hosts" >"$hosts_long"
  LC_ALL=C awk 'length($0) < 4' "$work/hosts" >"$hosts_short"

  local f
  for f in "$LOGS/q1-metal-sp.log" "$LOGS/q1-metal.log" "$LOGS/q1-metal.log.1" "$LOGS/q1-metal.log.2" "$LOGS/q1-metal.log.3" "$LOGS/q1-metal.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 20 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1
  done
  for f in "$LOGS/flip-trace.log" "$LOGS/flip-trace.log.1" "$LOGS/flip-trace.log.2" "$LOGS/flip-trace.log.3" "$LOGS/flip-trace.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 5 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0
  done

  local qcon=""
  for f in "$Q1M_GAME/qw/qconsole.log" "$Q1M_GAME/id1/qconsole.log" "$Q1M_HOME/qw/qconsole.log"; do
    if [[ -f "$f" ]]; then
      qcon="$f"
      break
    fi
  done
  [[ -z "$qcon" ]] || collect_add_log "$qcon" "$out/logs/qconsole.log" 5000000 0 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1

  if [[ -f "$Q1M_PREFS_CONF" ]]; then
    collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$Q1M_PREFS_CONF" >"$out/prefs.conf"
  else
    cmd_pref get | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/prefs.conf"
  fi
  if [[ -f "$Q1M_SOURCE_CONF" ]]; then
    collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$Q1M_SOURCE_CONF" >"$out/source.conf"
  elif [[ -f "$Q1M_SOURCE_FILE" ]]; then
    print -r -- "source=$(cat "$Q1M_SOURCE_FILE" 2>/dev/null || true)" | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/source.conf"
  fi

  local ver_file=""
  if [[ -f "$Q1M_APP/Contents/Resources/VERSION" ]]; then
    ver_file="$Q1M_APP/Contents/Resources/VERSION"
  elif [[ -f "$Q1M_BIN/VERSION" ]]; then
    ver_file="$Q1M_BIN/VERSION"
  fi
  [[ -z "$ver_file" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$ver_file" >"$out/VERSION"

  local plist="$Q1M_APP/Contents/Info.plist"
  local chosen="$(cat "$Q1M_SOURCE_FILE" 2>/dev/null || true)"
  [[ -n "$chosen" ]] || chosen="$(conf_get source)"
  local kind=unknown
  if [[ -f "$Q1M_GAME/id1/pak0.pak" ]]; then
    [[ -f "$Q1M_GAME/id1/pak1.pak" ]] && kind=full || kind=free
  fi
  {
    print -r -- "Quake Native logs, collected $(date '+%F %T %z')"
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
    print -r -- "Bundle: $([[ -d "$Q1M_APP" ]] && print present || print absent), exe=$([[ -x "$Q1M_APP/Contents/MacOS/$Q1M_EXE_NAME" ]] && print yes || print no), FirstStart=$([[ -x "$Q1M_APP/Contents/MacOS/FirstStart" ]] && print yes || print no), metallib=$([[ -f "$Q1M_APP/Contents/Resources/q1mtl.metallib" ]] && print yes || print no), ironwail=$([[ -x "$Q1M_APP/Contents/MacOS/ironwail" ]] && print yes || print no), iwmtl=$([[ -f "$Q1M_APP/Contents/Resources/iwmtl.metallib" ]] && print yes || print no)"
    print -r -- "Data: source=$chosen, kind=$kind, label=$(conf_get source_label)"
    print -r -- "Prefs: fps=$(pref_get fps), metal_hud=$(pref_get metal_hud), skip_launcher=$(pref_get skip_launcher), debug_logging=$(pref_get debug_logging)"
    print -r -- "Host OS: $Q1M_PLATFORM-$Q1M_ARCH"
    if [[ "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
      if [[ -d "$Q1M_APP" ]]; then
        local cs
        if cs=$(codesign --verify --deep --strict "$Q1M_APP" 2>&1); then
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
      print -r -- "Free space: $(df -h "${HOME:-/}" 2>/dev/null | LC_ALL=C awk 'NR == 2 { print $4 " of " $2 }' || print unknown)"
      print -r -- "GPU / Displays:"
      system_profiler SPDisplaysDataType 2>/dev/null | LC_ALL=C grep -E '^[[:space:]]*(Chipset Model|Total Number of Cores|Metal Support|Resolution|UI Looks like|Main Display|Display Type):' | head -24 || true
    else
      print -r -- "System probes: skipped (non-macOS or Q1M_COLLECT_SKIP_SYS=1)"
    fi
    if [[ -n "${Q1M_SCREEN_LIMIT:-}" ]]; then
      print -r -- "$Q1M_SCREEN_LIMIT" | LC_ALL=C awk '
        NR == 1 && NF == 3 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+\.[0-9]$/ && $3 ~ /^[0-9]+\.[0-9]$/ { ok = 1; f = $1; lo = $2; hi = $3 }
        END {
          if (ok && NR == 1) printf "Display limit now (macOS, the main screen): %d fps, refresh interval %s-%s ms\n", f, lo, hi
          else print "Display limit now: not known (not in the form the app passes)"
        }'
    fi
  } 2>&1 | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/system-info.txt"

  : >"$work/leaks"
  local rel chk_chat
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    f="$out/$rel"
    chk_chat=0
    case "$rel" in
      logs/q1-metal-sp.log|logs/q1-metal.log|logs/q1-metal.log.[1-4]|logs/qconsole.log) chk_chat=1 ;;
    esac
    if ! collect_leak_check "$f" "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$chk_chat"; then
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
  ( cd "$work" && zip -q -r -X "$name.zip" "$name" ) || die "could not create log zip"

  local zip_path=""
  if [[ -n "$arg" && "$arg" == *.zip ]]; then
    zip_path="${arg:A}"
    mkdir -p "${zip_path:h}" || die "could not create directory for $zip_path"
    mv -f "$work/$name.zip" "$zip_path" || die "could not write log zip to $zip_path"
  else
    local dest="${arg:-${HOME:-}/Desktop}"
    mkdir -p "$dest" 2>/dev/null || true
    zip_path="${dest:A}/$name.zip"
    if ! mv -f "$work/$name.zip" "$zip_path" 2>/dev/null; then
      local fallback="$LOGS"
      if [[ -z "${QOM_LOGS:-}" && -z "${QL_LOGS:-}" && "$UNAME_S" == Darwin ]]; then
        fallback="${HOME:-}/Library/Logs/$QOM_NAME"
      fi
      mkdir -p "$fallback" 2>/dev/null || die "could not write log zip to $dest or $fallback"
      zip_path="${fallback:A}/$name.zip"
      mv -f "$work/$name.zip" "$zip_path" || die "could not write log zip to $zip_path"
    fi
  fi
  print -r -- "$zip_path"
}

cmd_verify() {
  local dry=0 item changed
  local -a scopes=()
  while (( $# )); do
    case "$1" in
      --dry-run) dry=1 ;;
      --scope)
        shift
        (( $# )) && [[ "$1" != -* ]] || die "missing verify scope"
        while (( $# )) && [[ "$1" != -* ]]; do scopes+=("$1"); shift; done
        continue ;;
      *) die "unknown verify argument: $1" ;;
    esac
    shift
  done
  (( $#scopes )) || scopes=(full)
  if (( ${scopes[(I)auto]} )); then
    changed=$(git -C "$ROOT" diff --no-renames --name-only origin/quake/q1-metal...HEAD)
    scopes=(${scopes:#auto})
    for item in "${(@f)changed}"; do
      case "$item" in
        app/*|app/kit/*) scopes+=(launcher) ;;
        q1mtl/*|patches/ezquake-metal/*|scripts/test-q1-metal-shaders.zsh) scopes+=(renderer) ;;
        scripts/q1-metal.zsh) scopes+=(renderer scripts) ;;
        scripts/test-q1-metal-(bundle|ab|verify|source).zsh|scripts/q1-metal-ab.zsh|scripts/q1-nquake.list|release/*) scopes+=(scripts) ;;
        docs/design-assets/*) scopes+=(launcher) ;;
        docs/*) scopes+=(docs) ;;
        *) scopes+=(full) ;;
      esac
    done
  fi
  local -a gates=(source verify)
  local renderer=0 launcher=0 scripts=0
  for item in $scopes; do
    case "$item" in
      full) renderer=1; launcher=1; scripts=1 ;;
      renderer) renderer=1 ;;
      launcher) launcher=1 ;;
      scripts) scripts=1 ;;
      docs) ;;
      *) die "unknown verify scope: $item" ;;
    esac
  done
  (( ! scripts )) || gates+=(bundle ab)
  (( ! launcher )) || gates+=(swift handover)
  (( ! renderer )) || gates=(build $gates shaders shot shot3d feature-check timedemo restart-test)
  (( ! renderer || ! launcher || ! scripts )) || gates+=(install)
  say "verify gates: $gates"
  (( ! dry )) || return 0
  if (( renderer )); then
    STAGE_DIR=$(mktemp -d /tmp/q1m.XXXXXXXX)
    export Q1M_OFFSCREEN_DIR="$STAGE_DIR"
  fi
  for item in $gates; do
    case "$item" in
      source|verify|bundle|ab|shaders) Q1M_SRC="$Q1M_SRC" zsh "$Q1M_HERE/test-q1-metal-$item.zsh" ;;
      swift|handover)
        [[ "$UNAME_S" == Darwin ]] || continue
        acquire_lock
        no_game
        if [[ "$item" == swift ]]; then
          Q1N_SWIFT6=1 zsh "$ROOT/app/build.zsh" --render "$Q1M_WORK/renders"
        else
          zsh "$ROOT/app/test-handover.zsh"
        fi
        release_lock ;;
      install)
        [[ "$UNAME_S" != Darwin ]] || Q1M_FIRSTSTART="$ROOT/app/.build" "$Q1M_HERE/q1-metal.zsh" install ;;
      shot3d) Q1M_SYNTHETIC=1 "$Q1M_HERE/q1-metal.zsh" shot q1mtl ;;
      *) Q1M_SYNTHETIC=1 "$Q1M_HERE/q1-metal.zsh" "$item" ;;
    esac
  done
}

case "${1:-}" in
  verify)        shift; cmd_verify "$@" ;;
  fetch)         acquire_lock; mkdir -p "$Q1M_WORK" "$LOGS"; fetch_ezquake ;;
  build)         cmd_build ;;
  install)       shift; cmd_install "$@" ;;
  bundle-conf)   Q1M_FIRSTSTART="${Q1M_FIRSTSTART:-0}"; write_bundle ;;
  bundle-window) put_firststart "${2:?usage: scripts/q1-metal.zsh bundle-window <bundle>}" || die "no built first-start window (Q1M_FIRSTSTART=<its build folder>)"; build_sp "$2/Contents/Helpers/q1-sp" ;;
  source)        source_status ;;
  use)           shift; use_source "$@" ;;
  sp)            shift; cmd_sp "$@" ;;
  pref|prefs)    shift; cmd_pref "$@" ;;
  pro-defaults)  shift; (( $# == 0 )) || die "usage: scripts/q1-metal.zsh pro-defaults"; cmd_pro_defaults ;;
  import-config) shift; (( $# <= 1 )) || die "usage: scripts/q1-metal.zsh import-config [dir]"; cmd_import_config "${1:-}" ;;
  open-config)   shift; (( $# == 0 )) || die "usage: scripts/q1-metal.zsh open-config"; cmd_open_config ;;
  collect-logs)  shift; (( $# <= 1 )) || die "usage: scripts/q1-metal.zsh collect-logs [out.zip|dest_dir]"; cmd_collect_logs "${1:-}" ;;
  daily-check)   shift; daily_check "${1:-}" "${2:-}" ;;
  check)
    if [[ "${2:-}" == folder ]]; then
      check_folder "${3:-}"
    else
      audit_bundle "${2:-$Q1M_APP}" "${Q1M_BUNDLE:-checkout}"
    fi ;;
  play)          shift; cmd_play 0 "$@" ;;
  debug)         shift; cmd_play 1 "$@" ;;
  shot)          shift; cmd_shot "${1:-}" ;;
  feature-check) cmd_feature_check ;;
  timedemo)      shift; cmd_timedemo "${1:-}" ;;
  parity)        shift; cmd_parity "$@" ;;
  restart-test)  cmd_restart_test ;;
  status)        cmd_status ;;
  logs)          cmd_logs ;;
  stop)          cmd_stop ;;
  *)             die "usage: scripts/q1-metal.zsh verify [--scope auto|renderer|launcher|scripts|docs|full] [--dry-run] | fetch | build | install [--fast] | bundle-conf | bundle-window <bundle> | source | use depot [dir]|steam|folder <dir>|free|none | sp status|probe <dir>|import depot [dir]|steam|folder <dir>|mod <classic|rerelease> <dir> [name]|run <classic|rerelease> <game> <engine> | pref [get [key]|set key=val...|<key> [val]] | pro-defaults | import-config [dir] | open-config | collect-logs [out.zip|dest_dir] | check [folder <dir> | <app>] | play | debug | shot [demo] | feature-check | timedemo [demo] | parity [--compare <a.png> <b.png> | demo] | restart-test | status | logs | stop" ;;
esac
