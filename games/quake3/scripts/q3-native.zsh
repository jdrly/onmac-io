#!/bin/zsh
set -euo pipefail
[[ -z "${QOM_LOGS:-}" ]] || export QL_LOGS="$QOM_LOGS"
_SCRIPT_DIR="${${(%):-%x}:A:h}"
ROOT="${_SCRIPT_DIR:h}"
SHARED="${ROOT:h}/shared"
if [[ -f "$_SCRIPT_DIR/common.zsh" ]]; then
  source "$_SCRIPT_DIR/common.zsh"
else
  source "$SHARED/scripts/common.zsh"
fi

Q3N_WORK="${Q3N_WORK:-$WORK/q3-native}"
Q3N_SRC_DIR="${Q3N_SRC_DIR:-$Q3N_WORK/src}"
Q3N_Q3E_SRC="${Q3N_Q3E_SRC:-$Q3N_SRC_DIR/quake3e}"
Q3N_IOQ3_SRC="${Q3N_IOQ3_SRC:-$Q3N_SRC_DIR/ioq3}"
Q3N_SDL3_SRC="${Q3N_SDL3_SRC:-$Q3N_SRC_DIR/SDL}"
Q3N_CACHE="${${Q3N_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/q3-metal}:a}"
Q3N_BUILD="${Q3N_BUILD:-$Q3N_WORK/build}"
Q3N_QVM_BUILD="${Q3N_QVM_BUILD:-$Q3N_WORK/qvm-build}"
Q3N_FIXTURE="${Q3N_FIXTURE:-$Q3N_WORK/fixture}"
Q3N_FIXTURE_VMS="${Q3N_FIXTURE_VMS:-$Q3N_WORK/fixture-vms}"
Q3N_FIXTURE_GAME="${Q3N_FIXTURE_GAME:-q3m_fixture}"
Q3N_OFFSCREEN_HOME="${Q3N_OFFSCREEN_HOME:-$Q3N_WORK/offscreen}"
if [[ -n "${Q3N_PROBE_DIR:-}" ]]; then
  [[ "$Q3N_PROBE_DIR" == /* ]] || { print -r -- "[q3-native] Q3N_PROBE_DIR must be an absolute path: '$Q3N_PROBE_DIR'" >&2; exit 1; }
  mkdir -p "$Q3N_PROBE_DIR"
  LOGS="$Q3N_PROBE_DIR/logs" Q3N_OFFSCREEN_HOME="$Q3N_PROBE_DIR/offscreen" Q3N_BUILD_LOCK="$Q3N_PROBE_DIR/build.lock"
fi
Q3N_SHOT_SIZE="${Q3N_SHOT_SIZE:-1280x720}"
Q3N_SHOT_FRAMES="${Q3N_SHOT_FRAMES:-300}"
Q3N_PATCH_DIR="${Q3N_PATCH_DIR:-$ROOT/patches/quake3e}"

Q3N_RELEASE=0
if [[ -z "${Q3N_APP_VERSION:-}" && -f "$ROOT/scripts/release/quake3-native.zsh" ]]; then
  Q3N_APP_VERSION=$(sed -n 's/^APP_VERSION=//p' "$ROOT/scripts/release/quake3-native.zsh" | head -1)
fi
Q3N_APP_VERSION="${Q3N_APP_VERSION:-1.0.0}"
if [[ "${Q3N_BUNDLE:-}" == app ]]; then
  Q3N_BUNDLE=shared Q3N_RELEASE=1
  Q3N_BUNDLE_ID="${Q3N_BUNDLE_ID:-cz.jandrly.quake3onmac}"
  Q3N_BUNDLE_NAME="${Q3N_BUNDLE_NAME:-Quake III Native}"
  Q3N_APP="${Q3N_APP:-$Q3N_WORK/dist/$Q3N_BUNDLE_NAME.app}"
  [[ "$Q3N_APP_VERSION" == <->.<->.<-> ]] || { print -r -- "[q3-native] Q3N_APP_VERSION is not a version (1.0.0): '$Q3N_APP_VERSION'" >&2; exit 1; }
fi
if [[ "${Q3N_BUNDLE:-}" == pack ]]; then
  Q3N_BUNDLE=shared Q3N_FIRSTSTART=0 Q3N_FEED_URL="" Q3N_ED_PUBLIC_KEY=""
  Q3N_BUNDLE_ID="${Q3N_BUNDLE_ID:-cz.jandrly.quakeonmac.quake3.pack}"
fi
Q3N_APP="${${Q3N_APP:-$Q3N_WORK/Quake3Native.app}:A}"
Q3N_BUNDLE_ID="${Q3N_BUNDLE_ID:-cz.jandrly.quakeonmac.quake3}"
Q3N_BUNDLE_NAME="${Q3N_BUNDLE_NAME:-Quake III Native}"
Q3N_HOME="${Q3N_HOME:-${HOME:+$HOME/Library/Application Support/Quake3}}"
[[ -n "$Q3N_HOME" ]] || Q3N_HOME="$Q3N_WORK/home"
Q3N_STORE="${Q3N_STORE:-$Q3N_WORK/data}"
Q3N_SIGN_IDENTITY="${Q3N_SIGN_IDENTITY:--}"
Q3N_ENTITLEMENTS="${Q3N_ENTITLEMENTS:-$ROOT/scripts/release/quake3-native.entitlements.plist}"

Q3N_DEPOT_COPY="$Q3N_STORE/depot"
Q3N_STEAM_COPY="$Q3N_STORE/steam"
Q3N_IMPORTED="$Q3N_STORE/imported"
Q3N_CURRENT="$Q3N_STORE/current"
Q3N_SOURCE_CONF="$Q3N_STORE/source.conf"
Q3N_CONFIG_CONF="$Q3N_WORK/config.conf"
Q3N_PREFS_CONF="$Q3N_WORK/prefs.conf"
Q3N_BUSY="$Q3N_STORE/busy"

Q3N_STEAM_DEPOT_EXPLICIT=0
if (( ${+Q3N_STEAM_DEPOT} )); then
  Q3N_STEAM_DEPOT_EXPLICIT=1
else
  Q3N_STEAM_DEPOT=""
fi
Q3N_STEAM_TA_DEPOT_EXPLICIT=0
if (( ${+Q3N_STEAM_TA_DEPOT} )); then
  Q3N_STEAM_TA_DEPOT_EXPLICIT=1
else
  Q3N_STEAM_TA_DEPOT=""
fi
Q3N_STEAM_Q3_DIR_EXPLICIT=0
if (( ${+Q3N_STEAM_Q3_DIR} )); then
  Q3N_STEAM_Q3_DIR_EXPLICIT=1
else
  Q3N_STEAM_Q3_DIR=""
fi
Q3N_STEAM_TA_DIR_EXPLICIT=0
if (( ${+Q3N_STEAM_TA_DIR} )); then
  Q3N_STEAM_TA_DIR_EXPLICIT=1
else
  Q3N_STEAM_TA_DIR=""
fi

setopt extendedglob
zmodload -F zsh/stat b:zstat 2>/dev/null || true

Q3_URL=https://github.com/ec-/Quake3e
Q3_COMMIT=93a40f91bac25ad3076515148d5b4161863fb068
IOQ3_URL=https://github.com/ioquake/ioq3
IOQ3_COMMIT=52088b9eae247d8e321c8dc1fb49a879652854f9
Q3_SDL3_URL=https://github.com/libsdl-org/SDL
Q3_SDL3_COMMIT=fa2c02bb6e21974a89ea9824bc53c9932abe5f9c

UNAME_S="$(uname -s)"
case "$(uname -m)" in
  arm64|aarch64) Q3N_ARCH=aarch64 ;;
  x86_64|amd64)  Q3N_ARCH=x86_64 ;;
  *)             Q3N_ARCH="$(uname -m)" ;;
esac

if [[ "$UNAME_S" == Darwin ]]; then
  Q3N_PLATFORM=darwin
  Q3N_JOBS="${Q3N_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || print 4)}"
  Q3N_NICE=()
  LAUNCHER_ARCH="-arch arm64"
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
else
  Q3N_PLATFORM=linux
  Q3N_JOBS="${Q3N_JOBS:-4}"
  Q3N_NICE=(nice -n 19)
  LAUNCHER_ARCH=""
fi

Q3N_DED_EXE="quake3e.ded.$Q3N_ARCH"
Q3N_DED_BIN="$Q3N_BUILD/release-$Q3N_PLATFORM-$Q3N_ARCH/$Q3N_DED_EXE"
Q3N_CLIENT_EXE="quake3e.$Q3N_ARCH"
Q3N_CLIENT_BIN="$Q3N_BUILD/release-$Q3N_PLATFORM-$Q3N_ARCH/$Q3N_CLIENT_EXE"
Q3N_METALLIB="$Q3N_BUILD/release-$Q3N_PLATFORM-$Q3N_ARCH/q3mtl.metallib"

say() { print -r -- "[q3-native] $*"; }
die() { print -r -- "[q3-native] $*" >&2; exit 1; }

no_game() {
  [[ -z "${Q3N_PROBE_DIR:-}" ]] || return 0
  local g=$(ps -axww -o command= 2>/dev/null | grep -i -E '^[a-z]:\\.*\\(quakelive_steam|quake4|quake2)\.exe( |$)' | head -1 || true)
  [[ -n "$g" ]] || g=$(ps -axww -o comm= 2>/dev/null | grep -E '/(q2pro|ezquake[^/]*|ioquakelive[^/]*|quake3e[^/]*)$' | head -1 || true)
  [[ -z "$g" ]] || die "a game runs (${g[1,80]}): this waits until it has ended. Run the command again then"
}

zmodload zsh/system
BUILD_LOCK="${Q3N_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}"
LOCK_HELD=0
LOCK_PID=0
acquire_lock() {
  [[ "$UNAME_S" == Darwin || -n "${Q3N_BUILD_LOCK:-}" ]] || return 0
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
TRAPEXIT() { release_lock; }
TRAPINT() { release_lock; exit 130; }
TRAPTERM() { release_lock; exit 143; }

with_cache_lock() {
  local target=$1 lock="$1.lock" stage="" start=$SECONDS
  shift
  mkdir -p "${target:h}"
  until mkdir "$lock" 2>/dev/null; do
    (( SECONDS - start < 900 )) || die "timeout waiting for $lock"
    sleep 1
  done
  setopt localoptions localtraps
  trap "rmdir -- ${(q)lock}" EXIT
  trap 'exit 1' INT TERM HUP
  stage=$(mktemp -d "$target.stage.XXXXXXXX")
  trap "rm -rf -- ${(q)stage}; rmdir -- ${(q)lock}" EXIT
  unsetopt errexit
  ( set -e; "$@" )
}

prepare_mirror() {
  local url=$1 commit=$2 mirror="$target"
  if [[ ! -d "$mirror" ]]; then
    mirror="$stage/repo"
    git init --quiet --bare "$mirror"
  fi
  if ! git -C "$mirror" cat-file -e "$commit^{commit}" 2>/dev/null; then
    git -C "$mirror" fetch --quiet --depth=1 --no-tags "$url" "${commit}:refs/heads/pin-$commit"
  fi
  [[ "$mirror" == "$target" ]] || mv "$mirror" "$target"
}

fetch_pinned_repo() {
  local name=$1 url=$2 commit=$3 dst=$4 mirror="$Q3N_CACHE/mirrors/${1:l}.git"
  local -a entries=("$dst"/*(ND[1]))
  if [[ -L "$dst" || ( ! -d "$dst/.git" && $#entries != 0 ) ]]; then
    die "refusing to overwrite non-Git directory $dst"
  fi
  with_cache_lock "$mirror" prepare_mirror "$url" "$commit"
  if [[ ! -d "$dst/.git" ]]; then
    git clone --quiet --no-hardlinks --no-checkout --reference-if-able "$mirror" -b "pin-$commit" "$mirror" "$dst"
  elif ! git -C "$dst" cat-file -e "$commit^{commit}" 2>/dev/null; then
    git -C "$dst" fetch --quiet --depth=1 "$mirror" "$commit"
  fi
  git -C "$dst" update-ref --no-deref HEAD "$commit"
  if [[ "$name" != Quake3e ]]; then
    git -C "$dst" read-tree --reset -u "$commit"
    git -C "$dst" clean --quiet -fdx
  fi
}

apply_patches() {
  local src=$1 patch_dir=$2 LC_ALL=C tree p
  local -a patches=("$patch_dir"/*.patch(N))
  rm -f "$src/.q3n-patches"
  tree=$(
    export GIT_INDEX_FILE="${src:A}/.git/q3n-index"
    git -C "$src" read-tree HEAD || exit 1
    for p in "${patches[@]}"; do
      git -C "$src" apply --cached "$p" || exit 1
    done
    git -C "$src" write-tree
  ) || die "patches failed on Quake3e $Q3_COMMIT"
  git -C "$src" read-tree --reset -u "$tree"
  git -C "$src" clean --quiet -fdx -e code/q3mtl/
  print -rl -- "${patches[@]:t}" >"$src/.q3n-patches"
}

sync_q3mtl() {
  local src="$ROOT/q3mtl" dst="$Q3N_Q3E_SRC/code/q3mtl" f rel
  [[ -d "$src" ]] || die "missing $src"
  [[ ! -L "$dst" ]] || die "refusing to sync q3mtl through a symlink"
  for f in "$dst"/**/*(N@); do rm -f "$f"; done
  for f in "$dst"/**/*(N.); do
    [[ -f "$src/${f#$dst/}" ]] || rm -f "$f"
  done
  for f in "$src"/**/*(N.); do
    rel=${f#$src/}
    cmp -s "$f" "$dst/$rel" && continue
    mkdir -p "${dst}/${rel:h}"
    cp "$f" "$dst/$rel"
  done
}

enable_ccache() {
  if [[ "${Q3N_CCACHE:-1}" != 0 ]] && (( $+commands[ccache] )); then
    export CCACHE_DIR="$Q3N_CACHE/ccache" CCACHE_MAXSIZE=10G
    export CCACHE_BASEDIR="$Q3N_WORK" CCACHE_NOHASHDIR=true
    compiler_args=("CC=ccache ${CC:-cc}")
    cmake_args=(-DCMAKE_C_COMPILER_LAUNCHER=ccache)
  fi
}

dependency_paths() {
  local host="$Q3N_PLATFORM-$Q3N_ARCH" key
  key=$(print -rl -- "$Q3_SDL3_COMMIT" "$host" "$(sdl3_cmake_flags)" | sha256_of -)
  Q3N_SDL3_PREFIX="${Q3N_SDL3_PREFIX:-$Q3N_CACHE/deps/sdl3-$key}"
  key=$(print -rl -- "$IOQ3_COMMIT" "$host" "${MACOSX_DEPLOYMENT_TARGET:-}" | sha256_of -)
  Q3N_TOOLS="${Q3N_TOOLS:-$Q3N_CACHE/deps/ioq3-tools-$key}"
}

verify_q3e_ready() {
  [[ -f "$Q3N_Q3E_SRC/Makefile" ]] || die "Quake3e source not found in $Q3N_Q3E_SRC: run scripts/q3-native.zsh fetch"
  local head_sha
  head_sha=$(git -C "$Q3N_Q3E_SRC" rev-parse HEAD 2>/dev/null || true)
  [[ "$head_sha" == "$Q3_COMMIT" ]] || die "Quake3e HEAD is '${head_sha:-none}', expected $Q3_COMMIT: run scripts/q3-native.zsh fetch"
  local LC_ALL=C
  local -a want_patches=("$Q3N_PATCH_DIR"/*.patch(N:t)) have_patches=()
  [[ ! -s "$Q3N_Q3E_SRC/.q3n-patches" ]] || have_patches=("${(@f)$(<"$Q3N_Q3E_SRC/.q3n-patches")}")
  [[ -f "$Q3N_Q3E_SRC/.q3n-patches" && "${(j:,:)have_patches}" == "${(j:,:)want_patches}" ]] || \
    die "applied patch set (${(j:,:)have_patches:-none}) does not match $Q3N_PATCH_DIR (${(j:,:)want_patches:-none}): run scripts/q3-native.zsh fetch"
}

verify_sdl3_ready() {
  [[ -f "$Q3N_SDL3_SRC/CMakeLists.txt" ]] || die "SDL3 source not found in $Q3N_SDL3_SRC: run scripts/q3-native.zsh fetch"
  local head_sha
  head_sha=$(git -C "$Q3N_SDL3_SRC" rev-parse HEAD 2>/dev/null || true)
  [[ "$head_sha" == "$Q3_SDL3_COMMIT" ]] || die "SDL3 HEAD is '${head_sha:-none}', expected $Q3_SDL3_COMMIT: run scripts/q3-native.zsh fetch"
}

sdl3_cmake_flags() {
  local -a flags=(
    -DSDL_SHARED=OFF
    -DSDL_STATIC=ON
    -DSDL_RPATH=OFF
    -DSDL_OPENGL=OFF
    -DSDL_OPENGLES=OFF
    -DSDL_VULKAN=OFF
    -DSDL_TEST_LIBRARY=OFF
    -DSDL_TESTS=OFF
    -DSDL_EXAMPLES=OFF
  )
  if [[ "$UNAME_S" == Darwin ]]; then
    flags+=(
      -DSDL_METAL=ON
      -DCMAKE_OSX_ARCHITECTURES=arm64
      -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
    )
  else
    flags+=(
      -DSDL_METAL=OFF
      -DSDL_UNIX_CONSOLE_BUILD=ON
      -DSDL_X11=OFF
      -DSDL_WAYLAND=OFF
      -DSDL_KMSDRM=OFF
      -DSDL_ALSA=OFF
      -DSDL_PULSEAUDIO=OFF
      -DSDL_PIPEWIRE=OFF
      -DSDL_JACK=OFF
      -DSDL_SNDIO=OFF
      -DSDL_OSS=OFF
      -DSDL_DBUS=OFF
      -DSDL_IBUS=OFF
      -DSDL_UDEV=OFF
      -DSDL_LIBURING=OFF
    )
  fi
  print -rl -- "${flags[@]}"
}

build_sdl3() {
  whence -p cmake >/dev/null || die "cmake is not on the PATH"
  verify_sdl3_ready
  local -a flags=("${(@f)$(sdl3_cmake_flags)}")
  local stamp_file="$target/.sdl3-stamp"
  local lib="$Q3N_SDL3_PREFIX/lib/libSDL3.a"
  local pc="$Q3N_SDL3_PREFIX/lib/pkgconfig/sdl3.pc"
  local want_stamp="commit=$Q3_SDL3_COMMIT platform=$Q3N_PLATFORM arch=$Q3N_ARCH flags=${(j: :)flags}"
  if [[ -f "$stamp_file" && -s "$lib" && -s "$pc" && -s "$target/include/SDL3/SDL.h" && "$(<"$stamp_file")" == "$want_stamp" ]] &&
      grep -Fxq "prefix=$target" "$pc" && ar t "$lib" >/dev/null 2>&1; then
    say "static libSDL3.a at ${Q3_SDL3_COMMIT[1,8]}: cached"
    return 0
  fi
  say "building static libSDL3.a at ${Q3_SDL3_COMMIT[1,8]} ($Q3N_PLATFORM-$Q3N_ARCH, -j$Q3N_JOBS)"
  rm -rf "$Q3N_BUILD/sdl3"
  mkdir -p "$Q3N_BUILD" "$LOGS"
  local map="-ffile-prefix-map=${Q3N_SRC_DIR}/="
  local -a extra=("${cmake_args[@]}") gen=()
  if [[ "$UNAME_S" == Darwin ]]; then
    extra+=(-DCMAKE_OBJC_FLAGS="$map")
  fi
  whence -p ninja >/dev/null && gen=(-G Ninja)
  {
    ${Q3N_NICE[@]} cmake -S "$Q3N_SDL3_SRC" -B "$Q3N_BUILD/sdl3" "${gen[@]}" \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_FLAGS="$map" \
      -DCMAKE_INSTALL_PREFIX="$Q3N_SDL3_PREFIX" \
      "${flags[@]}" \
      "${extra[@]}" &&
    ${Q3N_NICE[@]} cmake --build "$Q3N_BUILD/sdl3" -j "$Q3N_JOBS" &&
    DESTDIR="$stage" ${Q3N_NICE[@]} cmake --install "$Q3N_BUILD/sdl3"
  } >"$LOGS/q3-native-build-sdl3.log" 2>&1 || {
    tail -40 "$LOGS/q3-native-build-sdl3.log" >&2
    die "static SDL3 build failed: $LOGS/q3-native-build-sdl3.log"
  }
  [[ -s "$stage$lib" && -s "$stage$target/include/SDL3/SDL.h" ]] || die "static libSDL3.a missing after build: $lib"
  [[ -s "$stage$pc" ]] || die "sdl3.pc missing after build: $pc"
  if [[ -f "$Q3N_BUILD/sdl3/CMakeCache.txt" ]]; then
    grep -q '^SDL_OPENGL:BOOL=OFF$' "$Q3N_BUILD/sdl3/CMakeCache.txt" || die "SDL3 CMakeCache enabled SDL_OPENGL"
    grep -q '^SDL_OPENGLES:BOOL=OFF$' "$Q3N_BUILD/sdl3/CMakeCache.txt" || die "SDL3 CMakeCache enabled SDL_OPENGLES"
    grep -q '^SDL_VULKAN:BOOL=OFF$' "$Q3N_BUILD/sdl3/CMakeCache.txt" || die "SDL3 CMakeCache enabled SDL_VULKAN"
  fi
  print -r -- "$want_stamp" >"$stage$stamp_file"
  publish_dependency "$stage$target"
}

cmd_fetch() {
  whence -p git >/dev/null || die "git is not on the PATH"
  no_game
  acquire_lock
  mkdir -p "$Q3N_SRC_DIR" "$LOGS"
  say "1/5 fetching Quake3e at ${Q3_COMMIT[1,8]}"
  fetch_pinned_repo "Quake3e" "$Q3_URL" "$Q3_COMMIT" "$Q3N_Q3E_SRC"
  say "2/5 fetching ioq3 at ${IOQ3_COMMIT[1,8]}"
  fetch_pinned_repo "ioq3" "$IOQ3_URL" "$IOQ3_COMMIT" "$Q3N_IOQ3_SRC"
  say "3/5 fetching SDL3 at ${Q3_SDL3_COMMIT[1,8]}"
  fetch_pinned_repo "SDL3" "$Q3_SDL3_URL" "$Q3_SDL3_COMMIT" "$Q3N_SDL3_SRC"
  say "4/5 applying patches from $Q3N_PATCH_DIR"
  apply_patches "$Q3N_Q3E_SRC" "$Q3N_PATCH_DIR"
  say "5/5 syncing q3mtl/ into $Q3N_Q3E_SRC/code/q3mtl"
  sync_q3mtl
  local -a applied=()
  [[ ! -s "$Q3N_Q3E_SRC/.q3n-patches" ]] || applied=("${(@f)$(<"$Q3N_Q3E_SRC/.q3n-patches")}")
  say "fetched Quake3e ${Q3_COMMIT[1,8]} (${#applied} patch(es) applied), ioq3 ${IOQ3_COMMIT[1,8]}, and SDL3 ${Q3_SDL3_COMMIT[1,8]}"
}

cmd_build_ded() {
  local tool
  for tool in make cc; do
    whence -p "$tool" >/dev/null || die "$tool is not on the PATH"
  done
  verify_q3e_ready
  no_game
  acquire_lock
  mkdir -p "$Q3N_BUILD" "$LOGS"
  local -a compiler_args=() cmake_args=()
  enable_ccache
  [[ "$UNAME_S" != Darwin ]] || prepare_macos_make_dir "$Q3N_BUILD/release-$Q3N_PLATFORM-$Q3N_ARCH"
  say "building $Q3N_DED_EXE ($Q3N_PLATFORM-$Q3N_ARCH, -j$Q3N_JOBS)"
  local extra_cflags="-ffile-prefix-map=${Q3N_SRC_DIR}/= -ffile-prefix-map=$ROOT/="
  {
    ${Q3N_NICE[@]} make -C "$Q3N_Q3E_SRC" "${compiler_args[@]}" -j"$Q3N_JOBS" \
      BUILD_DIR="$Q3N_BUILD" \
      PLATFORM="$Q3N_PLATFORM" \
      ARCH="$Q3N_ARCH" \
      ARCHEXT=".$Q3N_ARCH" \
      BUILD_CLIENT=0 \
      BUILD_SERVER=1 \
      USE_SDL=0 \
      USE_LOCAL_HEADERS=0 \
      USE_OPENGL=0 \
      USE_OPENGL2=0 \
      USE_VULKAN=0 \
      USE_OPENGL_API=0 \
      USE_VULKAN_API=0 \
      USE_CURL=0 \
      USE_OGG_VORBIS=0 \
      CFLAGS="$extra_cflags" \
      release
  } >"$LOGS/q3-native-build-ded.log" 2>&1 || { tail -40 "$LOGS/q3-native-build-ded.log" >&2; die "dedicated server build failed: $LOGS/q3-native-build-ded.log"; }
  [[ -x "$Q3N_DED_BIN" ]] || die "dedicated server binary missing after build: $Q3N_DED_BIN"
  if [[ "$UNAME_S" == Darwin ]]; then
    [[ "$(lipo -archs "$Q3N_DED_BIN" 2>/dev/null || true)" == "arm64" ]] || die "$Q3N_DED_EXE arch is not arm64"
  fi
  say "built $Q3N_DED_BIN"
}

cmd_build_client() {
  local tool
  for tool in make cc nm cmake pkg-config; do
    whence -p "$tool" >/dev/null || die "$tool is not on the PATH"
  done
  verify_q3e_ready
  verify_sdl3_ready
  no_game
  acquire_lock
  dependency_paths
  local -a compiler_args=() cmake_args=()
  enable_ccache
  [[ "$UNAME_S" != Darwin ]] || prepare_macos_make_dir "$Q3N_BUILD/release-$Q3N_PLATFORM-$Q3N_ARCH"
  with_cache_lock "$Q3N_SDL3_PREFIX" build_sdl3
  sync_q3mtl
  mkdir -p "$Q3N_BUILD" "$LOGS"
  local rel_dir="$Q3N_BUILD/release-$Q3N_PLATFORM-$Q3N_ARCH"
  rm -f "$rel_dir/client/sdl_gamma.o"
  say "building $Q3N_CLIENT_EXE ($Q3N_PLATFORM-$Q3N_ARCH, q3mtl + static SDL3, -j$Q3N_JOBS)"
  local extra_cflags="-ffile-prefix-map=${Q3N_SRC_DIR}/= -ffile-prefix-map=$ROOT/="
  local -a make_args=(
    BUILD_DIR="$Q3N_BUILD"
    PLATFORM="$Q3N_PLATFORM"
    ARCH="$Q3N_ARCH"
    ARCHEXT=".$Q3N_ARCH"
    BUILD_CLIENT=1
    BUILD_SERVER=0
    USE_METAL=1
    USE_SDL3=1
    USE_LOCAL_HEADERS=0
    RENDERER_DEFAULT=metal
    USE_VULKAN=1
    USE_VULKAN_API=0
    USE_OPENGL=0
    USE_OPENGL2=0
    USE_OPENGL_API=0
    USE_RENDERER_DLOPEN=0
    USE_CURL=1
    CFLAGS="$extra_cflags"
  )
  if [[ "$UNAME_S" == Darwin ]]; then
    make_args+=(USE_CURL_DLOPEN=0)
  fi
  {
    PKG_CONFIG_LIBDIR="$Q3N_SDL3_PREFIX/lib/pkgconfig" \
    PKG_CONFIG_PATH="" \
    ${Q3N_NICE[@]} make -C "$Q3N_Q3E_SRC" "${compiler_args[@]}" -j"$Q3N_JOBS" "${make_args[@]}" release
  } >"$LOGS/q3-native-build-client.log" 2>&1 || { tail -40 "$LOGS/q3-native-build-client.log" >&2; die "client build failed: $LOGS/q3-native-build-client.log"; }
  [[ -x "$Q3N_CLIENT_BIN" ]] || die "client binary missing after build: $Q3N_CLIENT_BIN"
  [[ ! -e "$rel_dir/client/sdl_gamma.o" ]] || die "sdl_gamma.o must not be compiled in SDL3/Metal build"

  local bad_vk bad_obj
  bad_vk=$(nm "$Q3N_CLIENT_BIN" 2>/dev/null | grep -E ' [A-Za-z] _?(vk|VK)[A-Za-z0-9_]*$' | head -5 || true)
  [[ -z "$bad_vk" ]] || die "$Q3N_CLIENT_EXE contains forbidden Vulkan symbols: $bad_vk"
  bad_obj=$(nm "$rel_dir"/client/*.o "$rel_dir"/rendm/*.o 2>/dev/null | grep -E ' [A-Za-z] _?(vk|VK|SDL_(GL|Vulkan)_)[A-Za-z0-9_]*$' | head -5 || true)
  [[ -z "$bad_obj" ]] || die "$Q3N_CLIENT_EXE objects reference forbidden GL/Vulkan symbols: $bad_obj"

  if [[ "$UNAME_S" == Darwin ]]; then
    [[ "$(lipo -archs "$Q3N_CLIENT_BIN" 2>/dev/null || true)" == "arm64" ]] || die "$Q3N_CLIENT_EXE arch is not arm64"
    [[ -f "$Q3N_METALLIB" ]] || die "q3mtl.metallib missing after build: $Q3N_METALLIB"
    local bad_libs curl_lib
    bad_libs=$(otool -L "$Q3N_CLIENT_BIN" 2>/dev/null | grep -iE 'OpenGL|vulkan|MoltenVK|libSDL|SDL[23]\.framework' | head -5 || true)
    [[ -z "$bad_libs" ]] || die "$Q3N_CLIENT_EXE links forbidden graphics or dynamic SDL libraries: $bad_libs"
    curl_lib=$(otool -L "$Q3N_CLIENT_BIN" 2>/dev/null | grep -F '/usr/lib/libcurl.4.dylib' || true)
    [[ -n "$curl_lib" ]] || die "$Q3N_CLIENT_EXE does not link Apple system /usr/lib/libcurl.4.dylib"
  else
    local bad_libs
    bad_libs=$(ldd "$Q3N_CLIENT_BIN" 2>/dev/null | grep -iE 'libGL(\.so|X)|libvulkan|libSDL' | head -5 || true)
    [[ -z "$bad_libs" ]] || die "$Q3N_CLIENT_EXE links forbidden graphics or dynamic SDL libraries: $bad_libs"
  fi
  say "built $Q3N_CLIENT_BIN (static SDL3, zero vk* symbols, zero OpenGL/Vulkan/dynamic-SDL libs)"
}

publish_dependency() {
  if [[ -d "$target" ]]; then
    [[ "$target" == "$Q3N_CACHE/deps/"(ioq3-tools|sdl3)-[0-9a-f](#c64) ||
       -f "$target/.sdl3-stamp" || -f "$target/.q3n-tools" ]] || die "refusing to replace unmarked $target"
    mv "$target" "$stage/old"
  fi
  mv "$1" "$target"
}

tools_ready() {
  local f
  for f in q3asm q3cpp q3lcc q3rcc; do
    [[ -x "$1/$f" && -s "$1/$f" ]] || return 1
  done
}

build_qvm_tools() {
  local stamp="$IOQ3_COMMIT $Q3N_PLATFORM $Q3N_ARCH${MACOSX_DEPLOYMENT_TARGET:+ $MACOSX_DEPLOYMENT_TARGET}"
  if [[ -f "$target/.q3n-tools" && "$(<"$target/.q3n-tools")" == "$stamp" ]] && tools_ready "$target"; then
    say "cached ioq3 tools"
    return 0
  fi
  local Q3N_TOOLS="$stage/tools"
  local lcc_root="$Q3N_IOQ3_SRC/code/tools/lcc"
  local asm_root="$Q3N_IOQ3_SRC/code/tools/asm"
  local -a cflags=(
    -O2
    -std=gnu99
    -fno-strict-aliasing
    -Wno-unused-result
    -Wno-pointer-to-int-cast
    -Wno-int-to-pointer-cast
    "-ffile-prefix-map=${Q3N_SRC_DIR}/="
    "-ffile-prefix-map=$ROOT/="
  )
  mkdir -p "$Q3N_TOOLS"

  ${Q3N_NICE[@]} cc "${cflags[@]}" \
    "$lcc_root/lburg/lburg.c" \
    "$lcc_root/lburg/gram.c" \
    -o "$Q3N_TOOLS/lburg"

  ${Q3N_NICE[@]} "$Q3N_TOOLS/lburg" \
    "$lcc_root/src/dagcheck.md" \
    "$Q3N_TOOLS/dagcheck.c"

  ${Q3N_NICE[@]} cc "${cflags[@]}" \
    "$lcc_root/cpp/cpp.c" \
    "$lcc_root/cpp/lex.c" \
    "$lcc_root/cpp/nlist.c" \
    "$lcc_root/cpp/tokens.c" \
    "$lcc_root/cpp/macro.c" \
    "$lcc_root/cpp/eval.c" \
    "$lcc_root/cpp/include.c" \
    "$lcc_root/cpp/hideset.c" \
    "$lcc_root/cpp/getopt.c" \
    "$lcc_root/cpp/unix.c" \
    -o "$Q3N_TOOLS/q3cpp"

  ${Q3N_NICE[@]} cc "${cflags[@]}" -I"$lcc_root/src" \
    "$lcc_root/src/alloc.c" \
    "$lcc_root/src/bind.c" \
    "$lcc_root/src/bytecode.c" \
    "$lcc_root/src/dag.c" \
    "$lcc_root/src/decl.c" \
    "$lcc_root/src/enode.c" \
    "$lcc_root/src/error.c" \
    "$lcc_root/src/event.c" \
    "$lcc_root/src/expr.c" \
    "$lcc_root/src/gen.c" \
    "$lcc_root/src/init.c" \
    "$lcc_root/src/inits.c" \
    "$lcc_root/src/input.c" \
    "$lcc_root/src/lex.c" \
    "$lcc_root/src/list.c" \
    "$lcc_root/src/main.c" \
    "$lcc_root/src/null.c" \
    "$lcc_root/src/output.c" \
    "$lcc_root/src/prof.c" \
    "$lcc_root/src/profio.c" \
    "$lcc_root/src/simp.c" \
    "$lcc_root/src/stmt.c" \
    "$lcc_root/src/string.c" \
    "$lcc_root/src/sym.c" \
    "$lcc_root/src/symbolic.c" \
    "$lcc_root/src/trace.c" \
    "$lcc_root/src/tree.c" \
    "$lcc_root/src/types.c" \
    "$Q3N_TOOLS/dagcheck.c" \
    -o "$Q3N_TOOLS/q3rcc"

  ${Q3N_NICE[@]} cc "${cflags[@]}" \
    "$lcc_root/etc/lcc.c" \
    "$lcc_root/etc/bytecode.c" \
    -o "$Q3N_TOOLS/q3lcc"

  ${Q3N_NICE[@]} cc "${cflags[@]}" \
    "$asm_root/q3asm.c" \
    "$asm_root/cmdlib.c" \
    -o "$Q3N_TOOLS/q3asm"
  tools_ready "$Q3N_TOOLS" || die "incomplete ioq3 tools"
  print -r -- "$stamp" >"$Q3N_TOOLS/.q3n-tools"
  publish_dependency "$Q3N_TOOLS"
}

compile_qvm_module() {
  local mod_name=$1 def_flag=$2 syscalls_asm=$3 out_qvm=$4
  shift 4
  local -a sources=("$@")
  local mod_dir="$Q3N_QVM_BUILD/$mod_name"
  local -a asm_files=()
  local src base asm_out
  rm -rf "$mod_dir"
  mkdir -p "$mod_dir" "${out_qvm:h}"

  for src in "${sources[@]}"; do
    base="${src:t:r}"
    asm_out="$mod_dir/${base}.asm"
    if [[ -n "$def_flag" ]]; then
      ${Q3N_NICE[@]} "$Q3N_TOOLS/q3lcc" "-D${def_flag}" -o "$asm_out" "$src"
    else
      ${Q3N_NICE[@]} "$Q3N_TOOLS/q3lcc" -o "$asm_out" "$src"
    fi
    asm_files+=("$asm_out")
  done
  asm_files+=("$syscalls_asm")
  ${Q3N_NICE[@]} "$Q3N_TOOLS/q3asm" -o "$out_qvm" "${asm_files[@]}"
}

cmd_fixture() {
  local tool
  for tool in cc python3; do
    whence -p "$tool" >/dev/null || die "$tool is not on the PATH"
  done
  case "${Q3N_FIXTURE_GAME:l}" in
    baseq3|demoq3|missionpack)
      die "Q3N_FIXTURE_GAME='$Q3N_FIXTURE_GAME' triggers FS_CheckIdPaks(): use a non-retail dir such as q3m_fixture"
      ;;
  esac
  [[ -d "$Q3N_IOQ3_SRC/code/tools/lcc" && -d "$Q3N_IOQ3_SRC/code/tools/asm" ]] || \
    die "ioq3 source not found in $Q3N_IOQ3_SRC: run scripts/q3-native.zsh fetch"
  local ioq3_head
  ioq3_head=$(git -C "$Q3N_IOQ3_SRC" rev-parse HEAD 2>/dev/null || true)
  [[ "$ioq3_head" == "$IOQ3_COMMIT" ]] || \
    die "ioq3 HEAD is '${ioq3_head:-none}', expected $IOQ3_COMMIT: run scripts/q3-native.zsh fetch"
  [[ -f "$ROOT/tests/q3vm/vmtest.c" ]] || die "missing $ROOT/tests/q3vm/vmtest.c"
  [[ -f "$ROOT/scripts/q3-native-fixture.py" ]] || die "missing $ROOT/scripts/q3-native-fixture.py"

  no_game
  acquire_lock
  dependency_paths
  mkdir -p "$Q3N_QVM_BUILD" "$Q3N_FIXTURE" "$Q3N_FIXTURE_VMS" "$LOGS"

  local src_code="$Q3N_IOQ3_SRC/code"
  local -a shared_sources=(
    "$src_code/qcommon/q_math.c"
    "$src_code/qcommon/q_shared.c"
  )
  local -a game_sources=(
    "$src_code/game/g_main.c"
    "$src_code/game/ai_chat.c"
    "$src_code/game/ai_cmd.c"
    "$src_code/game/ai_dmnet.c"
    "$src_code/game/ai_dmq3.c"
    "$src_code/game/ai_main.c"
    "$src_code/game/ai_team.c"
    "$src_code/game/ai_vcmd.c"
    "$src_code/game/bg_misc.c"
    "$src_code/game/bg_pmove.c"
    "$src_code/game/bg_slidemove.c"
    "$src_code/game/bg_lib.c"
    "$src_code/game/g_active.c"
    "$src_code/game/g_arenas.c"
    "$src_code/game/g_bot.c"
    "$src_code/game/g_client.c"
    "$src_code/game/g_cmds.c"
    "$src_code/game/g_combat.c"
    "$src_code/game/g_items.c"
    "$src_code/game/g_mem.c"
    "$src_code/game/g_misc.c"
    "$src_code/game/g_missile.c"
    "$src_code/game/g_mover.c"
    "$src_code/game/g_session.c"
    "$src_code/game/g_spawn.c"
    "$src_code/game/g_svcmds.c"
    "$src_code/game/g_target.c"
    "$src_code/game/g_team.c"
    "$src_code/game/g_trigger.c"
    "$src_code/game/g_utils.c"
    "$src_code/game/g_weapon.c"
    "${shared_sources[@]}"
  )
  local -a cgame_sources=(
    "$src_code/cgame/cg_main.c"
    "$src_code/game/bg_misc.c"
    "$src_code/game/bg_pmove.c"
    "$src_code/game/bg_slidemove.c"
    "$src_code/game/bg_lib.c"
    "$src_code/cgame/cg_consolecmds.c"
    "$src_code/cgame/cg_draw.c"
    "$src_code/cgame/cg_drawtools.c"
    "$src_code/cgame/cg_effects.c"
    "$src_code/cgame/cg_ents.c"
    "$src_code/cgame/cg_event.c"
    "$src_code/cgame/cg_info.c"
    "$src_code/cgame/cg_localents.c"
    "$src_code/cgame/cg_marks.c"
    "$src_code/cgame/cg_particles.c"
    "$src_code/cgame/cg_players.c"
    "$src_code/cgame/cg_playerstate.c"
    "$src_code/cgame/cg_predict.c"
    "$src_code/cgame/cg_scoreboard.c"
    "$src_code/cgame/cg_servercmds.c"
    "$src_code/cgame/cg_snapshot.c"
    "$src_code/cgame/cg_view.c"
    "$src_code/cgame/cg_weapons.c"
    "${shared_sources[@]}"
  )
  local -a ui_sources=(
    "$src_code/q3_ui/ui_main.c"
    "$src_code/game/bg_misc.c"
    "$src_code/game/bg_lib.c"
    "$src_code/q3_ui/ui_addbots.c"
    "$src_code/q3_ui/ui_atoms.c"
    "$src_code/q3_ui/ui_cdkey.c"
    "$src_code/q3_ui/ui_cinematics.c"
    "$src_code/q3_ui/ui_confirm.c"
    "$src_code/q3_ui/ui_connect.c"
    "$src_code/q3_ui/ui_controls2.c"
    "$src_code/q3_ui/ui_credits.c"
    "$src_code/q3_ui/ui_demo2.c"
    "$src_code/q3_ui/ui_display.c"
    "$src_code/q3_ui/ui_gameinfo.c"
    "$src_code/q3_ui/ui_ingame.c"
    "$src_code/q3_ui/ui_loadconfig.c"
    "$src_code/q3_ui/ui_menu.c"
    "$src_code/q3_ui/ui_mfield.c"
    "$src_code/q3_ui/ui_mods.c"
    "$src_code/q3_ui/ui_network.c"
    "$src_code/q3_ui/ui_options.c"
    "$src_code/q3_ui/ui_playermodel.c"
    "$src_code/q3_ui/ui_players.c"
    "$src_code/q3_ui/ui_playersettings.c"
    "$src_code/q3_ui/ui_preferences.c"
    "$src_code/q3_ui/ui_qmenu.c"
    "$src_code/q3_ui/ui_removebots.c"
    "$src_code/q3_ui/ui_saveconfig.c"
    "$src_code/q3_ui/ui_serverinfo.c"
    "$src_code/q3_ui/ui_servers2.c"
    "$src_code/q3_ui/ui_setup.c"
    "$src_code/q3_ui/ui_sound.c"
    "$src_code/q3_ui/ui_sparena.c"
    "$src_code/q3_ui/ui_specifyserver.c"
    "$src_code/q3_ui/ui_splevel.c"
    "$src_code/q3_ui/ui_sppostgame.c"
    "$src_code/q3_ui/ui_spskill.c"
    "$src_code/q3_ui/ui_startserver.c"
    "$src_code/q3_ui/ui_team.c"
    "$src_code/q3_ui/ui_teamorders.c"
    "$src_code/q3_ui/ui_video.c"
    "${shared_sources[@]}"
  )

  say "1/4 building q3lcc and q3asm from pinned ioq3 ${IOQ3_COMMIT[1,8]}"
  with_cache_lock "$Q3N_TOOLS" build_qvm_tools >"$LOGS/q3-native-qvm-tools.log" 2>&1 || {
    tail -40 "$LOGS/q3-native-qvm-tools.log" >&2
    die "qvm tools build failed: $LOGS/q3-native-qvm-tools.log"
  }

  say "2/4 compiling GPL qagame.qvm, cgame.qvm, ui.qvm, and vmtest.qvm"
  {
    compile_qvm_module qagame QAGAME "$src_code/game/g_syscalls.asm" "$Q3N_FIXTURE_VMS/qagame.qvm" "${game_sources[@]}"
    compile_qvm_module cgame CGAME "$src_code/cgame/cg_syscalls.asm" "$Q3N_FIXTURE_VMS/cgame.qvm" "${cgame_sources[@]}"
    compile_qvm_module ui UI "$src_code/ui/ui_syscalls.asm" "$Q3N_FIXTURE_VMS/ui.qvm" "${ui_sources[@]}"
    compile_qvm_module vmtest "" "$src_code/game/g_syscalls.asm" "$Q3N_FIXTURE_VMS/vmtest.qvm" "$ROOT/tests/q3vm/vmtest.c"
  } >"$LOGS/q3-native-qvm-compile.log" 2>&1 || {
    tail -40 "$LOGS/q3-native-qvm-compile.log" >&2
    die "QVM compilation failed: $LOGS/q3-native-qvm-compile.log"
  }

  say "3/4 generating synthetic fixture pk3s in $Q3N_FIXTURE ($Q3N_FIXTURE_GAME + vmtest)"
  rm -rf "$Q3N_FIXTURE/$Q3N_FIXTURE_GAME" "$Q3N_FIXTURE/vmtest"
  ${Q3N_NICE[@]} python3 "$ROOT/scripts/q3-native-fixture.py" \
    --output-dir "$Q3N_FIXTURE" \
    --game-dir "$Q3N_FIXTURE_GAME" \
    --vm-dir "$Q3N_FIXTURE_VMS" \
    --vmtest-qvm "$Q3N_FIXTURE_VMS/vmtest.qvm"

  say "4/4 auditing fixture provenance"
  ${Q3N_NICE[@]} python3 "$ROOT/scripts/q3-native-fixture.py" --audit \
    --output-dir "$Q3N_FIXTURE" \
    --game-dir "$Q3N_FIXTURE_GAME" \
    --vm-dir "$Q3N_FIXTURE_VMS" \
    --vmtest-qvm "$Q3N_FIXTURE_VMS/vmtest.qvm"

  say "fixture ready (zero-retail FS_CheckIdPaks-safe game dir: $Q3N_FIXTURE_GAME)"
  say "run GPL qagame: $Q3N_DED_BIN +set fs_basepath $Q3N_FIXTURE +set fs_homepath $Q3N_FIXTURE/home +set fs_basegame $Q3N_FIXTURE_GAME +set net_enabled 0 +set dedicated 1 +set vm_game 0 +set sv_pure 0 +map q3m_box +wait 10 +quit"
  say "run vmtest QVM: $Q3N_DED_BIN +set fs_basepath $Q3N_FIXTURE +set fs_homepath $Q3N_FIXTURE/home-vmtest +set fs_basegame $Q3N_FIXTURE_GAME +set fs_game vmtest +set net_enabled 0 +set dedicated 1 +set vm_game 0 +set sv_pure 0 +map q3m_box +wait 10 +quit"
}

cmd_jit_test() {
  no_game
  [[ -x "$ROOT/scripts/test-q3-vm.zsh" ]] || die "missing $ROOT/scripts/test-q3-vm.zsh"
  Q3N_WORK="$Q3N_WORK" \
  Q3N_BUILD="$Q3N_BUILD" \
  Q3N_FIXTURE="$Q3N_FIXTURE" \
  Q3N_FIXTURE_GAME="$Q3N_FIXTURE_GAME" \
  Q3N_DED_BIN="$Q3N_DED_BIN" \
    "$ROOT/scripts/test-q3-vm.zsh" "$@"
}

verify_tga_to_png() {
  local tga=$1 png=$2 want_w=$3 want_h=$4 mode=${5:-ui}
  python3 -B - "$tga" "$png" "$want_w" "$want_h" "$mode" <<'PY'
import struct, sys, zlib

tga_path, png_path = sys.argv[1], sys.argv[2]
want_w, want_h, mode = int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
raw = open(tga_path, "rb").read()
if len(raw) < 18:
    sys.exit(f"TGA too small: {tga_path}")
id_len, cmap_type, img_type, _, _, _, _, _, w, h, bpp, desc = struct.unpack("<BBBHHBHHHHBB", raw[:18])
if img_type != 2 or bpp != 24:
    sys.exit(f"unexpected TGA format type={img_type} bpp={bpp} in {tga_path}")
if (w, h) != (want_w, want_h):
    sys.exit(f"TGA dimensions {w}x{h} != expected {want_w}x{want_h}")
pixel_offset = 18 + id_len
pixel_bytes = w * h * 3
if len(raw) < pixel_offset + pixel_bytes:
    sys.exit(f"truncated TGA pixel data in {tga_path}")
pixels = raw[pixel_offset:pixel_offset + pixel_bytes]
top_down_src = bool(desc & 0x20)

rows = []
non_black = 0
top_half_lit = 0
top_half_sum = 0
top_half_px = 0
bot_half_sum = 0
bot_half_px = 0
top_band_h = max(2, int(h * 0.02))
bot_band_h = max(1, int(h * 0.15))
sky_x_lo = int(w * 0.25) * 3
sky_x_hi = max(int(w * 0.25) + 1, int(w * 0.75)) * 3
top_r = top_g = top_b = top_n = 0
bot_r = bot_g = bot_b = bot_n = 0
colors = set()
row_stride = w * 3
half_h = max(1, h // 2)

for y in range(h):
    src_y = y if top_down_src else (h - 1 - y)
    off = src_y * row_stride
    row_bgr = pixels[off:off + row_stride]
    row_rgb = bytearray(row_stride)
    in_top_half = y < half_h
    in_top_band = y < top_band_h
    in_bot_band = y >= h - bot_band_h
    for x in range(0, row_stride, 3):
        b, g, r = row_bgr[x], row_bgr[x + 1], row_bgr[x + 2]
        row_rgb[x] = r
        row_rgb[x + 1] = g
        row_rgb[x + 2] = b
        luma = r + g + b
        if luma:
            non_black += 1
            if in_top_half:
                top_half_lit += 1
        if in_top_half:
            top_half_sum += luma
            top_half_px += 1
        else:
            bot_half_sum += luma
            bot_half_px += 1
        if in_top_band and sky_x_lo <= x < sky_x_hi:
            top_r += r
            top_g += g
            top_b += b
            top_n += 1
        if in_bot_band:
            bot_r += r
            bot_g += g
            bot_b += b
            bot_n += 1
        if len(colors) < 64:
            colors.add((r, g, b))
    rows.append(b"\x00" + bytes(row_rgb))

if non_black == 0:
    sys.exit(f"rendered screenshot is completely black: {tga_path}")
if len(colors) < 2:
    sys.exit(f"rendered screenshot is uniform ({len(colors)} unique color): {tga_path}")

top_half_mean = top_half_sum / (top_half_px * 3.0) if top_half_px else 0.0
bot_half_mean = bot_half_sum / (bot_half_px * 3.0) if bot_half_px else 0.0
top_rgb = (top_r / top_n, top_g / top_n, top_b / top_n) if top_n else (0.0, 0.0, 0.0)
bot_rgb = (bot_r / bot_n, bot_g / bot_n, bot_b / bot_n) if bot_n else (0.0, 0.0, 0.0)

if mode == "ui":
    if top_half_lit == 0 or top_half_mean <= bot_half_mean + 8.0:
        sys.exit(
            f"UI/console orientation check failed (possible vertical flip): "
            f"top_mean={top_half_mean:.1f} bot_mean={bot_half_mean:.1f} top_lit={top_half_lit} ({tga_path})"
        )
elif mode == "3d":
    top_cool = top_rgb[2] - top_rgb[0]
    bot_warm = bot_rgb[0] - bot_rgb[2]
    if not (top_cool > 15.0 and bot_warm > 15.0):
        sys.exit(
            f"3D orientation check failed (sky/floor band inversion?): "
            f"top_rgb=({top_rgb[0]:.1f},{top_rgb[1]:.1f},{top_rgb[2]:.1f}) "
            f"bot_rgb=({bot_rgb[0]:.1f},{bot_rgb[1]:.1f},{bot_rgb[2]:.1f}) ({tga_path})"
        )
else:
    sys.exit(f"unknown verify_tga_to_png mode: {mode}")

def png_chunk(ctype, data):
    return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)

ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
idat = zlib.compress(b"".join(rows), 6)
png_bytes = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", idat) + png_chunk(b"IEND", b"")
with open(png_path, "wb") as f:
    f.write(png_bytes)
PY
}

verify_png_parity() {
  local p1=$1 p2=$2 max_mae=${3:-0.01}
  python3 -B - "$p1" "$p2" "$max_mae" <<'PY'
import struct, sys, zlib

def read_png(path):
    data = open(path, "rb").read()
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        sys.exit(f"invalid PNG signature: {path}")
    pos = 8
    ihdr = None
    idat = bytearray()
    while pos + 8 <= len(data):
        ln, ct = struct.unpack(">I4s", data[pos:pos + 8])
        ch = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if ct == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", ch)
        elif ct == b"IDAT":
            idat.extend(ch)
        elif ct == b"IEND":
            break
    if not ihdr:
        sys.exit(f"missing IHDR in {path}")
    w, h, _, ct, _, _, _ = ihdr
    bpp = 3 if ct == 2 else 4
    raw = zlib.decompress(bytes(idat))
    stride = w * bpp
    prev = bytearray(stride)
    rgb = bytearray(w * h * 3)
    for y in range(h):
        off = y * (stride + 1)
        ft = raw[off]
        row = bytearray(raw[off + 1:off + 1 + stride])
        if ft == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ft == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ft == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ft == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        if bpp == 3:
            rgb[y * w * 3:(y + 1) * w * 3] = row
        else:
            for x in range(w):
                rgb[(y * w + x) * 3:(y * w + x) * 3 + 3] = row[x * 4:x * 4 + 3]
        prev = row
    return w, h, rgb

w1, h1, a = read_png(sys.argv[1])
w2, h2, b = read_png(sys.argv[2])
max_mae = float(sys.argv[3])
if (w1, h1) != (w2, h2):
    sys.exit(f"PNG parity dimension mismatch: {w1}x{h1} != {w2}x{h2}")
sabs = maxd = diff_px = 0
for i in range(0, len(a), 3):
    px_d = 0
    for c in range(3):
        d = abs(a[i + c] - b[i + c])
        sabs += d
        if d > maxd:
            maxd = d
        if d > px_d:
            px_d = d
    if px_d > 0:
        diff_px += 1
mae = sabs / len(a)
if mae > max_mae:
    sys.exit(f"PNG parity failed: MAE={mae:.6f}/255 > {max_mae}/255 (max_diff={maxd}, diff_px={diff_px}/{w1 * h1})")
print(f"PNG parity OK: {w1}x{h1} MAE={mae:.6f}/255 max_diff={maxd} diff_px={diff_px}/{w1 * h1}")
PY
}

verify_q3_feature_log() {
  local log=$1 mode=$2
  python3 -B - "$log" "$mode" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
mode = sys.argv[2]

bad_val = re.findall(
    r"(?i)(MTLDebug[^\n]*|Metal API Validation[^\n]*|MTLGPUDebug[^\n]*|"
    r"failed assertion[^\n]*|Execution of the command buffer was aborted[^\n]*|"
    r"q3mtl: command buffer error[^\n]*)",
    text,
)
bad_val = [b for b in bad_val if not re.search(r"API Validation Enabled|Shader Validation Enabled", b, re.I)]
if bad_val:
    sys.exit("Metal validation error(s) detected:\n" + "\n".join(bad_val[:5]))

m = re.findall(
    r"q3mtl: shutdown complete alloc_bytes=(\d+) presenter_threads=(\d+) "
    r"frames=(\d+) draws=(\d+) "
    r"pso_total=(\d+) pso_after_frame1=(\d+) geom_max=(\d+) "
    r"vbo_allocs=(\d+) vbo_bytes=(\d+) vbo_draws=(\d+) vbo_ibo_draws=(\d+) vbo_idx=(\d+) "
    r"sky_draws=(\d+) fog_draws=(\d+) dlight_draws=(\d+) classic_bloom=(\d+) "
    r"flare_dots=(\d+) screenmap_passes=(\d+) shadow_draws=(\d+) static_tex_untracked=(\d+) "
    r"present_pass=(\d+) present_bypass=(\d+) present_inplace=(\d+) "
    r"present_color_allocs=(\d+) render_encoders=(\d+)",
    text,
)
if not m:
    sys.exit("missing q3mtl shutdown complete metrics line in log")

(
    alloc, threads, frames, draws,
    pso_total, pso_after1, geom_max,
    vbo_allocs, vbo_bytes, vbo_draws, vbo_ibo_draws, vbo_idx,
    sky_draws, fog_draws, dlight_draws, classic_bloom,
    flare_dots, screenmap_passes, shadow_draws, static_tex_untracked,
    present_pass, present_bypass, present_inplace,
    present_color_allocs, render_encoders,
) = map(int, m[-1])

init_inplace = re.findall(r"q3mtl: init complete .*inplace_gamma=(\d+)", text)
has_inplace = bool(init_inplace and int(init_inplace[-1]) == 1)
stats_lines = re.findall(r"q3mtl: stats frames=(\d+) fps=([0-9.]+)", text)

if threads != 0:
    sys.exit(f"presenter threads leaked: {threads}")
if frames < 10 or draws <= 0:
    sys.exit(f"insufficient frames/draws: frames={frames} draws={draws}")
if pso_total <= 0 or pso_after1 != 0:
    sys.exit(f"unexpected PSO counts: pso_total={pso_total} pso_after_frame1={pso_after1}")

if mode == "core":
    if not stats_lines:
        sys.exit("expected Q3M_STATS output lines in core pass")
    for name, val in (
        ("vbo_allocs", vbo_allocs),
        ("vbo_draws", vbo_draws),
        ("vbo_idx", vbo_idx),
        ("sky_draws", sky_draws),
        ("fog_draws", fog_draws),
        ("dlight_draws", dlight_draws),
        ("flare_dots", flare_dots),
        ("screenmap_passes", screenmap_passes),
        ("shadow_draws", shadow_draws),
    ):
        if val <= 0:
            sys.exit(f"core pass expected {name} > 0, got {val}")
    occl = re.findall(r"flare adds:(\d+) tests:(\d+) renders:(\d+)", text)
    if not any(int(t) >= 2 and int(r) == 1 for _, t, r in occl):
        sys.exit(f"expected flare occlusion (tests>=2, renders==1) in r_speeds 6 output; got {occl[-5:]}")
elif mode == "wire":
    if dlight_draws <= 0:
        sys.exit(f"wire/PM-dlight pass expected dlight_draws > 0, got {dlight_draws}")
elif mode == "singlepass":
    if not stats_lines:
        sys.exit("expected Q3M_STATS output lines in singlepass check")
    if not has_inplace:
        sys.exit("expected inplace_gamma=1 on Apple Silicon for singlepass check")
    if present_pass != 0:
        sys.exit(f"expected present_pass=0, got {present_pass}")
    if present_inplace <= 0:
        sys.exit(f"expected present_inplace>0, got {present_inplace}")
    if present_color_allocs != 0:
        sys.exit(f"expected zero presentColor allocation, got present_color_allocs={present_color_allocs}")
    if not (frames <= render_encoders <= frames + 1):
        sys.exit(
            f"expected single render pass per frame (frames <= render_encoders <= frames + 1), "
            f"got render_encoders={render_encoders} frames={frames}"
        )
elif mode == "fallback":
    if present_pass <= 0 or present_inplace != 0:
        sys.exit(f"expected fallback present_pass>0 and present_inplace=0, got present_pass={present_pass} present_inplace={present_inplace}")
else:
    sys.exit(f"unknown verify_q3_feature_log mode: {mode}")

print(
    f"q3mtl {mode} metrics OK: frames={frames} draws={draws} pso_total={pso_total} "
    f"pso_after_frame1={pso_after1} sky={sky_draws} fog={fog_draws} dlight={dlight_draws} "
    f"flares={flare_dots} screenmap={screenmap_passes} shadows={shadow_draws} "
    f"present_pass={present_pass} present_inplace={present_inplace} "
    f"present_color_allocs={present_color_allocs} render_encoders={render_encoders}"
)
PY
}

verify_q3_restart_log() {
  local log=$1 want_restarts=$2
  python3 -B - "$log" "$want_restarts" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
want = int(sys.argv[2])

bad_val = re.findall(
    r"(?i)(MTLDebug[^\n]*|Metal API Validation[^\n]*|MTLGPUDebug[^\n]*|"
    r"failed assertion[^\n]*|Execution of the command buffer was aborted[^\n]*|"
    r"q3mtl: command buffer error[^\n]*)",
    text,
)
bad_val = [b for b in bad_val if not re.search(r"API Validation Enabled|Shader Validation Enabled", b, re.I)]
if bad_val:
    sys.exit("Metal validation error(s) detected:\n" + "\n".join(bad_val[:5]))

inits = [(int(a), int(t)) for a, t in re.findall(r"q3mtl: init complete .*alloc_bytes=(\d+) presenter_threads=(\d+)", text)]
shuts = [(int(a), int(t)) for a, t in re.findall(r"q3mtl: shutdown complete alloc_bytes=(\d+) presenter_threads=(\d+)", text)]

if len(inits) < want + 1 or len(shuts) < want + 1:
    sys.exit(f"expected >= {want + 1} init/shutdown cycles, got inits={len(inits)} shutdowns={len(shuts)}")
leaked = [t for _, t in shuts if t != 0]
if leaked:
    sys.exit(f"presenter threads leaked on shutdown: {leaked}")
steady = [a for a, _ in inits[1:]]
lo, hi = min(steady), max(steady)
base = steady[0]
drift = ((hi - lo) / base * 100.0) if base > 0 else 0.0
if drift > 5.0:
    sys.exit(f"currentAllocatedSize drifted {drift:.2f}% (>5%) across {len(steady)} restarts: min={lo} max={hi} all={steady}")
if len(steady) >= 6:
    inc_steps = sum(1 for x, y in zip(steady, steady[1:]) if y > x)
    if steady[-1] > steady[0] and inc_steps >= len(steady) - 2:
        sys.exit(f"currentAllocatedSize grew monotonically across {len(steady)} restarts ({steady[0]} -> {steady[-1]}): {steady}")
print(f"restart-test OK: {len(inits) - 1} vid_restarts, 0 presenter threads leaked, steady alloc min={lo} max={hi} drift={drift:.2f}% (<=5%)")
PY
}

need_client_and_fixture() {
  whence -p python3 >/dev/null || die "python3 is not on the PATH"
  [[ -x "$Q3N_CLIENT_BIN" ]] || die "client binary missing ($Q3N_CLIENT_BIN): run scripts/q3-native.zsh build"
  [[ -f "$Q3N_FIXTURE/$Q3N_FIXTURE_GAME/z_q3m.pk3" ]] || die "synthetic fixture missing ($Q3N_FIXTURE/$Q3N_FIXTURE_GAME/z_q3m.pk3): run scripts/q3-native.zsh fixture"
  if [[ "$UNAME_S" == Darwin ]]; then
    [[ -f "$Q3N_METALLIB" ]] || die "q3mtl.metallib missing ($Q3N_METALLIB): run scripts/q3-native.zsh build"
  fi
  [[ "$Q3N_SHOT_SIZE" == <->x<-> ]] || die "Q3N_SHOT_SIZE must be WxH (got '$Q3N_SHOT_SIZE')"
}

run_q3_offscreen() {
  local limit=$1 log_file=$2
  shift 2
  local shot_w="${Q3N_SHOT_SIZE%x*}" shot_h="${Q3N_SHOT_SIZE#*x}"
  local rc=0 v
  local -a env_vars=(
    "Q3M_OFFSCREEN=1"
    "SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-dummy}"
    "SDL_AUDIODRIVER=${SDL_AUDIODRIVER:-dummy}"
  )
  if [[ "$UNAME_S" == Darwin ]]; then
    env_vars+=("Q3M_METALLIB=${Q3M_METALLIB:-$Q3N_METALLIB}")
    for v in Q3M_STATS Q3M_DEBUG Q3M_FLIP_TRACE Q3M_FORCE_PRESENT_PASS Q3M_INPLACE_GAMMA Q3M_MEMORYLESS_DEPTH MTL_DEBUG_LAYER MTL_SHADER_VALIDATION; do
      [[ -z "${(P)v:-}" ]] || env_vars+=("$v=${(P)v}")
    done
  else
    env_vars+=("Q3M_BACKEND=${Q3M_BACKEND:-null}")
    for v in Q3M_STATS Q3M_DEBUG Q3M_FORCE_PRESENT_PASS Q3M_INPLACE_GAMMA; do
      [[ -z "${(P)v:-}" ]] || env_vars+=("$v=${(P)v}")
    done
  fi

  mkdir -p "$Q3N_OFFSCREEN_HOME/$Q3N_FIXTURE_GAME" "$LOGS"
  rm -f "$log_file"
  (
    cd "$Q3N_OFFSCREEN_HOME" && \
    exec env "${env_vars[@]}" ${Q3N_NICE[@]} "$Q3N_CLIENT_BIN" \
      +set fs_basepath "$Q3N_FIXTURE" \
      +set fs_homepath "$Q3N_OFFSCREEN_HOME" \
      +set fs_basegame "$Q3N_FIXTURE_GAME" \
      +set net_enabled 0 +set sv_pure 0 \
      +set r_fullscreen 0 +set r_mode -1 \
      +set r_customwidth "$shot_w" +set r_customheight "$shot_h" \
      +set com_maxfps 250 +set r_swapInterval 0 \
      "$@" </dev/null >"$log_file" 2>&1
  ) &
  wait_within "$limit" $! || rc=$?
  (( rc == 0 )) || tail -40 "$log_file" >&2 || true
  (( rc != 124 )) || die "offscreen run did not end within ${limit}s and was terminated: $log_file"
  (( rc == 0 )) || die "offscreen run exited non-zero: $log_file"
}

cmd_shot() {
  need_client_and_fixture
  [[ "$Q3N_SHOT_FRAMES" == <-> ]] && (( Q3N_SHOT_FRAMES >= 10 )) || die "Q3N_SHOT_FRAMES must be an integer >= 10 (got '$Q3N_SHOT_FRAMES')"

  no_game
  acquire_lock
  mkdir -p "$Q3N_OFFSCREEN_HOME/$Q3N_FIXTURE_GAME" "$LOGS"

  local shot_w="${Q3N_SHOT_SIZE%x*}" shot_h="${Q3N_SHOT_SIZE#*x}"
  local wait_frames=$(( Q3N_SHOT_FRAMES - 5 ))
  local shot_tga="$Q3N_OFFSCREEN_HOME/$Q3N_FIXTURE_GAME/screenshots/q3m_ui.tga"
  local shot_png="$Q3N_OFFSCREEN_HOME/$Q3N_FIXTURE_GAME/screenshots/q3m_ui.png"
  local log_file="$LOGS/q3-native-shot.log"
  local limit=60
  [[ "$UNAME_S" != Darwin ]] || limit=90
  rm -f "$shot_tga" "$shot_png" "$Q3N_OFFSCREEN_HOME/$Q3N_FIXTURE_GAME/q3config.cfg"

  say "running $Q3N_SHOT_FRAMES-frame offscreen shot ($shot_w x $shot_h, fixture=$Q3N_FIXTURE_GAME)"
  Q3M_DEBUG=1 run_q3_offscreen "$limit" "$log_file" \
    +set cl_renderer opengl +cl_renderer \
    +set con_speed 9999 +wait 2 +toggleconsole \
    +echo "Q3MTL_UI_CHECK 0123456789 ABCDEFGHIJKLMNOPQRSTUVWXYZ" \
    +wait "$wait_frames" +screenshot q3m_ui +wait 3 +gfxinfo +quit

  grep -qE '"cl_renderer" is:"metal(\^7)?"' "$log_file" || { tail -40 "$log_file" >&2; die "cl_renderer is not locked to metal: $log_file"; }
  grep -q 'SDL audio initialized\.' "$log_file" || { tail -40 "$log_file" >&2; die "SDL3 audio stream did not initialize: $log_file"; }
  [[ -f "$shot_tga" ]] || { tail -40 "$log_file" >&2; die "screenshot TGA was not written at $shot_tga: $log_file"; }

  if [[ "$UNAME_S" == Darwin ]]; then
    grep -q 'q3mtl: init complete' "$log_file" || { tail -40 "$log_file" >&2; die "q3mtl Metal backend did not initialize: $log_file"; }
    ! grep -q 'q3mtl-null' "$log_file" || { tail -40 "$log_file" >&2; die "Darwin build unexpectedly ran q3mtl-null: $log_file"; }
    verify_tga_to_png "$shot_tga" "$shot_png" "$shot_w" "$shot_h" ui || die "offscreen TGA->PNG verification failed for $shot_tga"
    say "macOS Metal offscreen shot passed ($shot_png, $log_file)"
  else
    local summary
    summary=$(grep -E 'q3mtl-null shutdown: ' "$log_file" | tail -1 || true)
    [[ -n "$summary" ]] || { tail -40 "$log_file" >&2; die "q3mtl-null shutdown counters missing: $log_file"; }
    python3 -B - "$summary" "$Q3N_SHOT_FRAMES" <<'PY' || die "q3mtl-null counters check failed ($summary): $log_file"
import re, sys

line, min_frames = sys.argv[1], int(sys.argv[2])
vals = {k: int(v) for k, v in re.findall(r"([a-z0-9_]+)=([0-9]+)", line)}
for key in ("frames", "draws", "images", "uploads", "pipelines"):
    if key not in vals:
        sys.exit(f"missing counter {key} in: {line}")
if vals["frames"] < min_frames:
    sys.exit(f"frames={vals['frames']} < expected {min_frames}")
for key in ("draws", "images", "uploads", "pipelines"):
    if vals[key] <= 0:
        sys.exit(f"{key}={vals[key]} must be > 0")
PY
    say "Linux headless null shot passed ($summary)"
  fi
}

verify_null_feature_pass() {
  local log_file=$1 pass_name=$2
  local summary
  summary=$(grep -E 'q3mtl-null shutdown: ' "$log_file" | tail -1 || true)
  [[ -n "$summary" ]] || { tail -40 "$log_file" >&2; die "q3mtl-null shutdown counters missing in $pass_name: $log_file"; }
  python3 -B - "$summary" "$pass_name" <<'PY' || { tail -40 "$log_file" >&2; die "q3mtl-null $pass_name assertions failed ($summary): $log_file"; }
import re, sys

line, mode = sys.argv[1], sys.argv[2]
vals = {k: int(v) for k, v in re.findall(r"([a-z0-9_]+)=([0-9]+)", line)}

def req_gt(key, lo=0):
    if key not in vals:
        sys.exit(f"missing counter {key}")
    if vals[key] <= lo:
        sys.exit(f"{key}={vals[key]} must be > {lo}")

def req_eq(key, want):
    if key not in vals:
        sys.exit(f"missing counter {key}")
    if vals[key] != want:
        sys.exit(f"{key}={vals[key]} != expected {want}")

req_gt("frames", 15)
req_gt("draws", 0)
req_gt("pipelines", 0)
req_eq("pso_after_frame1", 0)
req_eq("leaks", 0)
req_gt("readbacks", 0)

if mode == "core":
    req_gt("indexed", 0)
    req_gt("vbos", 0)
    req_gt("sky_draws", 0)
    req_gt("merged_lightmaps", 0)
    req_gt("merged_lm_uploads", 1)
    req_eq("overbright_bits", 1)
    req_gt("fog_draws", 0)
    req_gt("dlight_legacy_draws", 0)
    req_gt("portal_draws", 0)
    req_gt("screenmap_passes", 0)
    req_gt("flares", 0)
    req_gt("shadow_volume_draws", 0)
    req_gt("shadow_finish_draws", 0)
    req_eq("stencil_bits", 8)
    req_gt("cinematic_uploads", 0)
elif mode == "wire":
    req_gt("dlight_pm_draws", 0)
    req_gt("wireframe_draws", 0)
elif mode == "singlepass":
    req_eq("msaa_samples", 4)
    req_eq("overbright_bits", 1)
    req_eq("present_pass", 0)
    req_gt("present_inplace", 0)
    req_eq("present_color_allocs", 0)
    if vals.get("render_encoders") != vals.get("frames"):
        sys.exit(f"render_encoders={vals.get('render_encoders')} != frames={vals.get('frames')}")
else:
    sys.exit(f"unknown null feature mode: {mode}")
PY
  say "Linux null $pass_name OK ($summary)"
}

cmd_feature_check() {
  need_client_and_fixture
  no_game
  acquire_lock

  local gdir="$Q3N_OFFSCREEN_HOME/$Q3N_FIXTURE_GAME"
  local sdir="$gdir/screenshots"
  local shot_w="${Q3N_SHOT_SIZE%x*}" shot_h="${Q3N_SHOT_SIZE#*x}"
  local limit=60
  [[ "$UNAME_S" != Darwin ]] || limit=120
  mkdir -p "$gdir" "$LOGS"
  rm -f "$gdir/q3config.cfg" "$gdir"/q3m_feat_*.cfg(N) "$sdir"/q3m_feat_*.tga(N) "$sdir"/q3m_feat_*.png(N) \
        "$Q3N_OFFSCREEN_HOME"/q3m_feat_*.trace(N)

  cat >"$gdir/q3m_feat_core.cfg" <<'CFG'
devmap q3m_box
wait 35
screenshot q3m_feat_core
wait 3
gfxinfo
quit
CFG

  cat >"$gdir/q3m_feat_wire.cfg" <<'CFG'
devmap q3m_box
wait 25
screenshot q3m_feat_wire
wait 3
quit
CFG

  cat >"$gdir/q3m_feat_singlepass.cfg" <<'CFG'
devmap q3m_box
wait 25
screenshot q3m_feat_singlepass
wait 3
quit
CFG

  local -a core_cvars=(
    +set r_mergeLightmaps 1 +set r_overBrightBits 1 +set r_vbo 1
    +set r_dynamiclight 1 +set r_dlightMode 0 +set r_flares 1 +set r_speeds 6
    +set cg_shadows 2 +set r_shadows 2 +set r_ext_multisample 0
    +set r_gamma 1.0 +set r_bloom 0 +set cl_inGameVideo 1
  )
  local -a wire_cvars=(
    +set r_vbo 1 +set r_dynamiclight 1 +set r_dlightMode 1
    +set r_showtris 1 +set r_flares 0 +set cg_shadows 0 +set r_shadows 0
    +set r_ext_multisample 0 +set r_gamma 1.0 +set r_bloom 0
  )
  local -a singlepass_cvars=(
    +set r_vbo 1 +set r_mergeLightmaps 1 +set r_overBrightBits 1
    +set r_ext_multisample 4 +set r_gamma 1.5 +set r_bloom 0
    +set r_flares 0 +set cg_shadows 0 +set r_shadows 0
    +set r_dynamiclight 0 +set fixedtime 20
    +set r_noportals 2 +set r_drawentities 0 +set cg_draw3dIcons 0 +set cg_drawGun 0
  )

  say "feature-check 1/3: skybox, merged lightmaps + overbright, fog, legacy dlights, portal/screenmap, flare occlusion, stencil shadows, RoQ cinematic"
  local log1="$LOGS/q3-native-feature-core.log"
  local trace1="$Q3N_OFFSCREEN_HOME/q3m_feat_core.trace"
  rm -f "$gdir/q3config.cfg"
  if [[ "$UNAME_S" == Darwin ]]; then
    MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION="${MTL_SHADER_VALIDATION-1}" Q3M_STATS=10 Q3M_FLIP_TRACE="$trace1" \
      run_q3_offscreen "$limit" "$log1" "${core_cvars[@]}" +exec q3m_feat_core.cfg
    [[ -f "$sdir/q3m_feat_core.tga" ]] || die "feature-check 1/3 TGA missing: $sdir/q3m_feat_core.tga"
    verify_tga_to_png "$sdir/q3m_feat_core.tga" "$sdir/q3m_feat_core.png" "$shot_w" "$shot_h" 3d || die "feature-check 1/3 pixel check failed"
    verify_q3_feature_log "$log1" core || die "feature-check 1/3 metrics failed: $log1"
    [[ -s "$trace1" ]] || die "Q3M_FLIP_TRACE missing at $trace1"
    python3 -B "$SHARED/applauncher/flipread.py" --window 4 "$trace1" || die "../shared/applauncher/flipread.py failed on $trace1"
  else
    Q3M_DEBUG=1 run_q3_offscreen "$limit" "$log1" "${core_cvars[@]}" +exec q3m_feat_core.cfg
    [[ -f "$sdir/q3m_feat_core.tga" ]] || die "feature-check 1/3 TGA missing: $sdir/q3m_feat_core.tga"
    verify_null_feature_pass "$log1" core
  fi

  say "feature-check 2/3: PM dynamic lights (r_dlightMode 1) + wireframe (r_showtris 1 via fillModeNonSolid)"
  local log2="$LOGS/q3-native-feature-wire.log"
  rm -f "$gdir/q3config.cfg"
  if [[ "$UNAME_S" == Darwin ]]; then
    MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION="${MTL_SHADER_VALIDATION-1}" Q3M_STATS=10 \
      run_q3_offscreen "$limit" "$log2" "${wire_cvars[@]}" +exec q3m_feat_wire.cfg
    [[ -f "$sdir/q3m_feat_wire.tga" ]] || die "feature-check 2/3 TGA missing: $sdir/q3m_feat_wire.tga"
    verify_tga_to_png "$sdir/q3m_feat_wire.tga" "$sdir/q3m_feat_wire.png" "$shot_w" "$shot_h" 3d || die "feature-check 2/3 pixel check failed"
    verify_q3_feature_log "$log2" wire || die "feature-check 2/3 metrics failed: $log2"
  else
    Q3M_DEBUG=1 run_q3_offscreen "$limit" "$log2" "${wire_cvars[@]}" +exec q3m_feat_wire.cfg
    [[ -f "$sdir/q3m_feat_wire.tga" ]] || die "feature-check 2/3 TGA missing: $sdir/q3m_feat_wire.tga"
    verify_null_feature_pass "$log2" wire
  fi

  say "feature-check 3/3: 4x MSAA + in-place tile gamma (r_gamma 1.5) + single render pass budget + readback"
  local log3="$LOGS/q3-native-feature-singlepass.log"
  local trace3="$Q3N_OFFSCREEN_HOME/q3m_feat_singlepass.trace"
  rm -f "$gdir/q3config.cfg"
  if [[ "$UNAME_S" == Darwin ]]; then
    MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION="${MTL_SHADER_VALIDATION-1}" Q3M_STATS=10 Q3M_FORCE_PRESENT_PASS=1 Q3M_INPLACE_GAMMA=1 Q3M_FLIP_TRACE="$trace3" \
      run_q3_offscreen "$limit" "$log3" "${singlepass_cvars[@]}" +exec q3m_feat_singlepass.cfg
    [[ -f "$sdir/q3m_feat_singlepass.tga" ]] || die "feature-check 3/3 TGA missing: $sdir/q3m_feat_singlepass.tga"
    verify_tga_to_png "$sdir/q3m_feat_singlepass.tga" "$sdir/q3m_feat_singlepass.png" "$shot_w" "$shot_h" 3d || die "feature-check 3/3 pixel check failed"
    verify_q3_feature_log "$log3" singlepass || die "feature-check 3/3 metrics failed: $log3"
    [[ -s "$trace3" ]] || die "Q3M_FLIP_TRACE missing at $trace3"
    python3 -B "$SHARED/applauncher/flipread.py" --window 4 "$trace3" || die "../shared/applauncher/flipread.py failed on $trace3"

    cat >"$gdir/q3m_feat_fallback.cfg" <<'CFG'
devmap q3m_box
wait 25
screenshot q3m_feat_fallback
wait 3
quit
CFG
    local log3b="$LOGS/q3-native-feature-fallback.log"
    rm -f "$gdir/q3config.cfg"
    MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION="${MTL_SHADER_VALIDATION-1}" Q3M_STATS=10 Q3M_FORCE_PRESENT_PASS=1 Q3M_INPLACE_GAMMA=0 \
      run_q3_offscreen "$limit" "$log3b" "${singlepass_cvars[@]}" +exec q3m_feat_fallback.cfg
    [[ -f "$sdir/q3m_feat_fallback.tga" ]] || die "feature-check 3b fallback TGA missing: $sdir/q3m_feat_fallback.tga"
    verify_tga_to_png "$sdir/q3m_feat_fallback.tga" "$sdir/q3m_feat_fallback.png" "$shot_w" "$shot_h" 3d || die "feature-check 3b fallback pixel check failed"
    verify_q3_feature_log "$log3b" fallback || die "feature-check 3b fallback metrics failed: $log3b"
    verify_png_parity "$sdir/q3m_feat_singlepass.png" "$sdir/q3m_feat_fallback.png" 2.0 || die "feature-check in-place vs fallback gamma parity failed"
    say "macOS Metal feature-check passed all 3 passes + in-place gamma parity"
  else
    Q3M_DEBUG=1 Q3M_FORCE_PRESENT_PASS=1 Q3M_INPLACE_GAMMA=1 \
      run_q3_offscreen "$limit" "$log3" "${singlepass_cvars[@]}" +exec q3m_feat_singlepass.cfg
    [[ -f "$sdir/q3m_feat_singlepass.tga" ]] || die "feature-check 3/3 TGA missing: $sdir/q3m_feat_singlepass.tga"
    verify_null_feature_pass "$log3" singlepass
    say "Linux headless null feature-check passed all 10 3D features across 3 passes"
  fi
}

cmd_restart_test() {
  need_client_and_fixture
  no_game
  acquire_lock

  local gdir="$Q3N_OFFSCREEN_HOME/$Q3N_FIXTURE_GAME"
  local cfg="$gdir/q3m_restart_test.cfg"
  local log_file="$LOGS/q3-native-restart.log"
  local limit=90 i
  [[ "$UNAME_S" != Darwin ]] || limit=180
  mkdir -p "$gdir" "$LOGS"
  rm -f "$gdir/q3config.cfg" "$cfg"

  {
    print -r -- "devmap q3m_box"
    print -r -- "wait 60"
    for (( i = 1; i <= 20; i++ )); do
      print -r -- "vid_restart"
      print -r -- "wait 60"
    done
    print -r -- "quit"
  } >"$cfg"

  say "running 20x vid_restart stability test on q3m_box (fixture=$Q3N_FIXTURE_GAME)"
  if [[ "$UNAME_S" == Darwin ]]; then
    MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION="${MTL_SHADER_VALIDATION-1}" Q3M_STATS=1 \
      run_q3_offscreen "$limit" "$log_file" +set com_maxfps 100 +set r_vbo 1 +set r_mergeLightmaps 1 +exec q3m_restart_test.cfg
    verify_q3_restart_log "$log_file" 20 || die "macOS 20x vid_restart verification failed: $log_file"
  else
    Q3M_DEBUG=1 run_q3_offscreen "$limit" "$log_file" +set com_maxfps 100 +set r_vbo 1 +set r_mergeLightmaps 1 +exec q3m_restart_test.cfg
    python3 -B - "$log_file" 20 <<'PY' || { tail -40 "$log_file" >&2; die "Linux 20x vid_restart verification failed: $log_file"; }
import re, sys

text = open(sys.argv[1], errors="replace").read()
want = int(sys.argv[2])
win_inits = len(re.findall(r"Using 24 color bits, 24 depth, 8 stencil display", text))
if win_inits != 1:
    sys.exit(f"expected SDL window to be created once across {want}x vid_restart, got {win_inits}")
snd_inits = len(re.findall(r"SDL audio initialized\.", text))
if snd_inits < want + 1:
    sys.exit(f"expected sound to restart across {want}x vid_restart (>= {want + 1} inits), got {snd_inits}")
lines = re.findall(r"q3mtl-null shutdown: [^\n]+", text)
if len(lines) < want + 1:
    sys.exit(f"expected >= {want + 1} shutdowns, got {len(lines)}")
world_cycles = 0
for idx, line in enumerate(lines):
    vals = {k: int(v) for k, v in re.findall(r"([a-z0-9_]+)=([0-9]+)", line)}
    for key in ("live_geom", "live_storage", "live_images", "live_vbos", "leaks"):
        if vals.get(key) != 0:
            sys.exit(f"resource leak on shutdown #{idx}: {key}={vals.get(key)} ({line})")
    if vals.get("vbos", 0) > 0 and vals.get("merged_lightmaps", 0) > 0:
        world_cycles += 1
if world_cycles < want:
    sys.exit(f"expected >= {want} world-loaded vid_restart cycles (vbos>0, merged_lightmaps>0), got {world_cycles}")
last_vals = {k: int(v) for k, v in re.findall(r"([a-z0-9_]+)=([0-9]+)", lines[-1])}
if last_vals.get("restarts", -1) < want:
    sys.exit(f"final restarts={last_vals.get('restarts')} < expected {want}")
print(f"Linux 20x vid_restart OK: window_inits={win_inits}, {len(lines)} shutdowns, {world_cycles} world cycles, restarts={last_vals['restarts']}, 0 leaks")
PY
    say "Linux headless null 20x vid_restart passed ($log_file)"
  fi

  local mod_log="$LOGS/q3-native-modswitch.log"
  rm -f "$Q3N_OFFSCREEN_HOME/vmtest/q3config.cfg"
  local -a mod_args=(
    +set com_maxfps 100
    +set fs_game vmtest
    +wait 20
    +vid_restart
    +wait 60
    +game_restart "$Q3N_FIXTURE_GAME"
    +wait 60
    +fs_game
    +wait 10
    +quit
  )

  say "running mod-switch window-preservation test (vmtest -> $Q3N_FIXTURE_GAME)"
  if [[ "$UNAME_S" == Darwin ]]; then
    MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION="${MTL_SHADER_VALIDATION-1}" Q3M_STATS=1 \
      run_q3_offscreen "$limit" "$mod_log" "${mod_args[@]}"
  else
    Q3M_DEBUG=1 run_q3_offscreen "$limit" "$mod_log" "${mod_args[@]}"
  fi
  python3 -B - "$mod_log" "$UNAME_S" <<'PY' || { tail -40 "$mod_log" >&2; die "mod-switch restart verification failed: $mod_log"; }
import re, sys

text = open(sys.argv[1], errors="replace").read()
uname = sys.argv[2]
win_inits = len(re.findall(r"Using 24 color bits, 24 depth, 8 stencil display", text))
if win_inits != 1:
    sys.exit(f"expected SDL window to stay alive (1 init) across mod switch, got {win_inits}")
snd_inits = len(re.findall(r"SDL audio initialized\.", text))
if snd_inits < 2:
    sys.exit(f"expected sound to restart on kept-window vid_restart (>= 2 inits), got {snd_inits}")
if "33 files in 2 pk3 files" not in text:
    sys.exit("expected vmtest mod to mount (33 files in 2 pk3 files)")
if not re.search(r'"fs_game" is:"(?:\^7)?"', text):
    sys.exit("expected fs_game to reset to empty string after returning to base game")
if uname == "Darwin":
    shuts = re.findall(r"q3mtl: shutdown complete [^\n]+", text)
    if len(shuts) < 2:
        sys.exit(f"expected >= 2 Metal shutdowns across mod switch, got {len(shuts)}")
    for idx, line in enumerate(shuts):
        m = re.search(r"presenter_threads=([0-9]+)", line)
        if not m or int(m.group(1)) != 0:
            sys.exit(f"presenter thread leak on mod-switch shutdown #{idx}: {line}")
else:
    shuts = re.findall(r"q3mtl-null shutdown: [^\n]+", text)
    if len(shuts) < 2:
        sys.exit(f"expected >= 2 null shutdowns across mod switch, got {len(shuts)}")
    for idx, line in enumerate(shuts):
        vals = {k: int(v) for k, v in re.findall(r"([a-z0-9_]+)=([0-9]+)", line)}
        for key in ("live_geom", "live_storage", "live_images", "live_vbos", "leaks"):
            if vals.get(key) != 0:
                sys.exit(f"resource leak on mod-switch shutdown #{idx}: {key}={vals.get(key)} ({line})")
print(f"mod-switch OK: window_inits={win_inits}, shutdowns={len(shuts)}, fs_game reset cleanly, 0 leaks")
PY
  say "mod-switch window-preservation test passed ($mod_log)"
}

run_q3_defaults_probe() {
  local limit=$1 home_dir=$2 log_file=$3 preserve_home=0 with_debug=0
  shift 3
  while (( $# > 0 )); do
    case "$1" in
      --preserve-home) preserve_home=1; shift ;;
      --debug)         with_debug=1; shift ;;
      *)               break ;;
    esac
  done
  local rc=0
  local -a env_args=(
    -u Q3M_STATS
    -u Q3M_FLIP_TRACE
  )
  if (( ! with_debug )); then
    env_args+=(-u Q3M_DEBUG)
  fi
  env_args+=(
    "Q3M_OFFSCREEN=1"
    "SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-dummy}"
    "SDL_AUDIODRIVER=${SDL_AUDIODRIVER:-dummy}"
  )
  if (( with_debug )); then
    env_args+=("Q3M_DEBUG=1")
  fi
  if [[ "$UNAME_S" == Darwin ]]; then
    env_args+=("Q3M_METALLIB=${Q3M_METALLIB:-$Q3N_METALLIB}")
  else
    env_args+=("Q3M_BACKEND=${Q3M_BACKEND:-null}")
  fi

  rm -f "$log_file"
  if (( ! preserve_home )); then
    rm -rf "$home_dir"
  fi
  mkdir -p "$home_dir/$Q3N_FIXTURE_GAME" "$LOGS"
  (
    cd "$home_dir" && \
    exec env "${env_args[@]}" ${Q3N_NICE[@]} "$Q3N_CLIENT_BIN" \
      +set fs_basepath "$Q3N_FIXTURE" \
      +set fs_homepath "$home_dir" \
      +set fs_basegame "$Q3N_FIXTURE_GAME" \
      +set net_enabled 0 +set sv_pure 0 \
      "$@" </dev/null >"$log_file" 2>&1
  ) &
  wait_within "$limit" $! || rc=$?
  (( rc == 0 )) || tail -40 "$log_file" >&2 || true
  (( rc != 124 )) || die "defaults-check run did not end within ${limit}s and was terminated: $log_file"
  (( rc == 0 )) || die "defaults-check run exited non-zero: $log_file"
}

cmd_defaults_check() {
  dependency_paths
  need_client_and_fixture
  no_game
  acquire_lock

  local droot="$Q3N_OFFSCREEN_HOME/defaults-check"
  local startup_log="$LOGS/q3-native-defaults-startup.log"
  local cvar_log="$LOGS/q3-native-defaults-cvarlist.log"
  local existing_log="$LOGS/q3-native-defaults-existing.log"
  local mod_fresh_log="$LOGS/q3-native-defaults-mod-fresh.log"
  local mod_inherit_log="$LOGS/q3-native-defaults-mod-inherit.log"
  local limit=45
  [[ "$UNAME_S" != Darwin ]] || limit=60

  say "defaults-check 1/5: quiet default startup console (no Q3M_DEBUG / Q3M_STATS) and first-run q3config.cfg"
  run_q3_defaults_probe "$limit" "$droot/startup" "$startup_log" +wait 5 +quit

  python3 -B - "$startup_log" "$droot/startup/$Q3N_FIXTURE_GAME/q3config.cfg" 120 <<'PY' || { tail -40 "$startup_log" >&2; die "quiet default startup console check failed: $startup_log"; }
import os, re, sys

lines = open(sys.argv[1], errors="replace").read().splitlines()
cfg_path = sys.argv[2]
max_lines = int(sys.argv[3])
if len(lines) < 10:
    sys.exit(f"startup console unexpectedly short ({len(lines)} lines)")
if len(lines) > max_lines:
    sys.exit(f"startup console exceeded clean ceiling: {len(lines)} > {max_lines} lines")

bad_patterns = (
    (r"\bQ3M_", "Q3M_ debug token"),
    (r"\[q3m-vm\]", "q3m-vm debug line"),
    (r"\[q3m-fov\]", "q3m-fov debug line"),
    (r"q3mtl:\s*(init|shutdown)\s+complete", "q3mtl verbose init/shutdown line"),
    (r"q3mtl-null shutdown:", "q3mtl-null verbose shutdown line"),
)
for pat, label in bad_patterns:
    hits = [l for l in lines if re.search(pat, l)]
    if hits:
        sys.exit(f"unexpected {label} in default startup console: {hits[0]}")

if not os.path.isfile(cfg_path):
    sys.exit(f"first-run q3config.cfg was not written at {cfg_path}")
cfg = open(cfg_path, errors="replace").read()
want_cfg = {
    "ui_cdkeychecked": "1",
    "r_fovAspectAdjust": "1",
    "r_picmip": "0",
    "r_vertexLight": "0",
    "r_textureMode": "GL_LINEAR_MIPMAP_LINEAR",
    "com_hunkMegs": "256",
    "cg_fov": "110",
    "cg_trueLightning": "1",
    "cg_enemyModel": "tankjr/pm",
    "cg_enemyColors": "iiiii",
    "cg_forceColors": "1",
    "cg_teamRails": "2",
    "rate": "25000",
    "snaps": "40",
    "cl_maxpackets": "125",
    "cl_timeNudge": "0",
    "cg_smoothClients": "0",
    "cg_predictItems": "0",
    "cg_bobup": "0",
    "cg_bobpitch": "0",
    "cg_bobroll": "0",
    "cg_runpitch": "0",
    "cg_runroll": "0",
    "cg_drawTimer": "1",
    "cg_crosshairHealth": "0",
    "cg_crosshairSize": "20",
}
for k, v in want_cfg.items():
    pat = rf'(?im)^seta\s+{re.escape(k)}\s+"{re.escape(v)}"\s*$'
    if not re.search(pat, cfg):
        sys.exit(f"missing expected first-run entry seta {k} \"{v}\" in {cfg_path}")

for bad_k, bad_v in (("model", "tankjr"), ("headmodel", "tankjr"), ("cg_forceModel", "1")):
    bad_pat = rf'(?im)^seta\s+{re.escape(bad_k)}\s+"{re.escape(bad_v)}"\s*$'
    if re.search(bad_pat, cfg):
        sys.exit(f"unexpected first-run entry seta {bad_k} \"{bad_v}\" in {cfg_path}")

print(f"quiet startup console OK: {len(lines)} lines (ceiling {max_lines}), 0 debug lines, {len(want_cfg)} first-run cfg cvars archived")
PY

  say "defaults-check 2/5: cvarlist engine, Protocol 68, CD-key skip, Hor+ FOV, and first-run competitive defaults"
  run_q3_defaults_probe "$limit" "$droot/cvarlist" "$cvar_log" \
    +set cl_renderer opengl +set r_fbo 0 +wait 2 +cvarlist +quit

  python3 -B - "$cvar_log" <<'PY' || { tail -40 "$cvar_log" >&2; die "cvarlist defaults check failed: $cvar_log"; }
import re, sys

text = open(sys.argv[1], errors="replace").read()
cvars = {}
for line in text.splitlines():
    m = re.match(r'^([A-Za-z ?]{1,10})\s+([A-Za-z0-9_]+)\s+"([^"]*)"\s*$', line)
    if m:
        cvars[m.group(2)] = (m.group(1).strip(), m.group(3))

expected_exact = {
    "r_ext_multisample": "4",
    "r_fbo": "1",
    "r_fovAspectAdjust": "1",
    "r_picmip": "0",
    "r_vertexLight": "0",
    "r_fastsky": "0",
    "r_overBrightBits": "1",
    "r_swapInterval": "0",
    "r_textureMode": "GL_LINEAR_MIPMAP_LINEAR",
    "r_ext_max_anisotropy": "16",
    "in_mouse": "1",
    "com_maxfps": "125",
    "com_maxfpsUnfocused": "0",
    "com_hunkMegs": "256",
    "cl_renderer": "metal",
    "protocol": "68",
    "sv_master1": "master.quake3arena.com",
    "sv_master2": "directory.ioquake3.org",
    "sv_master3": "master.maverickservers.com",
    "sv_master4": "master.ioquake3.org",
    "sv_master5": "master.quakeservers.net",
    "cl_allowDownload": "1",
    "ui_cdkeychecked": "1",
    "rate": "25000",
    "snaps": "40",
    "cl_maxpackets": "125",
    "cl_timeNudge": "0",
    "cg_fov": "110",
    "cg_trueLightning": "1",
    "cg_enemyModel": "tankjr/pm",
    "cg_enemyColors": "iiiii",
    "cg_forceColors": "1",
    "cg_teamRails": "2",
    "model": "sarge",
    "headmodel": "sarge",
    "cg_smoothClients": "0",
    "cg_predictItems": "0",
    "cg_bobup": "0",
    "cg_bobpitch": "0",
    "cg_bobroll": "0",
    "cg_runpitch": "0",
    "cg_runroll": "0",
    "cg_drawTimer": "1",
    "cg_crosshairHealth": "0",
    "cg_crosshairSize": "20",
}
for name, want in expected_exact.items():
    if name not in cvars:
        sys.exit(f"missing cvar in cvarlist: {name}")
    flags, val = cvars[name]
    if val != want:
        sys.exit(f"{name}='{val}', expected '{want}' (flags='{flags}')")

if cvars.get("cg_forceModel", ("", ""))[1] == "1":
    sys.exit("cg_forceModel must not be set to 1 on first run")

for rom_name in ("r_fbo", "cl_renderer", "protocol"):
    flags, val = cvars[rom_name]
    if "R" not in flags:
        sys.exit(f"{rom_name}='{val}' is not CVAR_ROM (flags='{flags}')")

for arch_name in ("ui_cdkeychecked", "r_fovAspectAdjust"):
    if "A" not in cvars[arch_name][0]:
        sys.exit(f"{arch_name} is not CVAR_ARCHIVE (flags='{cvars[arch_name][0]}')")

print(
    "cvarlist defaults OK: ui_cdkeychecked=1 r_fovAspectAdjust=1(A) r_picmip=0 r_vertexLight=0 "
    "r_fastsky=0 r_overBrightBits=1 r_textureMode=GL_LINEAR_MIPMAP_LINEAR r_ext_max_anisotropy=16 "
    "com_hunkMegs=256 rate=25000 r_ext_multisample=4 r_fbo=1(ROM) cl_renderer=metal(ROM) "
    "protocol=68(ROM) model=sarge headmodel=sarge + 21 competitive first-run defaults (cg_fov=110)"
)
PY

  say "defaults-check 3/5: existing q3config.cfg preservation and fresh/inherited mod config behavior"
  rm -rf "$droot/existing"
  mkdir -p "$droot/existing/$Q3N_FIXTURE_GAME"
  cat >"$droot/existing/$Q3N_FIXTURE_GAME/q3config.cfg" <<'CFG'
seta cg_fov "115"
seta cg_trueLightning "0"
seta cg_forceModel "0"
seta cg_enemyModel "keel/pm"
seta cg_enemyColors "4444"
seta cg_forceColors "0"
seta cg_teamRails "0"
seta model "sarge"
seta headmodel "sarge"
seta rate "15000"
seta snaps "20"
seta cl_maxpackets "60"
seta cl_timeNudge "-10"
seta cg_smoothClients "1"
seta cg_predictItems "1"
seta cl_allowDownload "0"
seta cg_bobup "0.005"
seta cg_bobpitch "0.002"
seta cg_bobroll "0.002"
seta cg_runpitch "0.002"
seta cg_runroll "0.005"
seta cg_drawTimer "0"
seta cg_crosshairHealth "1"
seta cg_crosshairSize "28"
seta r_picmip "3"
seta r_vertexLight "1"
seta r_fastsky "1"
seta r_textureMode "GL_LINEAR_MIPMAP_NEAREST"
seta r_ext_max_anisotropy "4"
seta com_hunkMegs "192"
CFG

  run_q3_defaults_probe "$limit" "$droot/existing" "$existing_log" --preserve-home \
    +wait 2 +cvarlist +quit

  run_q3_defaults_probe "$limit" "$droot/mod-fresh" "$mod_fresh_log" \
    +set fs_game cpma_fresh +wait 2 +cvarlist +quit

  run_q3_defaults_probe "$limit" "$droot/existing" "$mod_inherit_log" --preserve-home \
    +set fs_game cpma_inherit +wait 2 +cvarlist +quit

  python3 -B - "$existing_log" "$mod_fresh_log" "$mod_inherit_log" <<'PY' || { tail -40 "$existing_log" >&2; die "existing/mod config preservation check failed"; }
import re, sys

def parse_cvars(path):
    out = {}
    for line in open(path, errors="replace").read().splitlines():
        m = re.match(r'^([A-Za-z ?]{1,10})\s+([A-Za-z0-9_]+)\s+"([^"]*)"\s*$', line)
        if m:
            out[m.group(2)] = (m.group(1).strip(), m.group(3))
    return out

existing = parse_cvars(sys.argv[1])
want_existing = {
    "ui_cdkeychecked": "1",
    "r_fovAspectAdjust": "1",
    "cg_fov": "115",
    "cg_trueLightning": "0",
    "cg_forceModel": "0",
    "cg_enemyModel": "keel/pm",
    "cg_enemyColors": "4444",
    "cg_forceColors": "0",
    "cg_teamRails": "0",
    "model": "sarge",
    "headmodel": "sarge",
    "rate": "15000",
    "snaps": "20",
    "cl_maxpackets": "60",
    "cl_timeNudge": "-10",
    "cg_smoothClients": "1",
    "cg_predictItems": "1",
    "cl_allowDownload": "0",
    "cg_bobup": "0.005",
    "cg_bobpitch": "0.002",
    "cg_bobroll": "0.002",
    "cg_runpitch": "0.002",
    "cg_runroll": "0.005",
    "cg_drawTimer": "0",
    "cg_crosshairHealth": "1",
    "cg_crosshairSize": "28",
    "r_picmip": "3",
    "r_vertexLight": "1",
    "r_fastsky": "1",
    "r_textureMode": "GL_LINEAR_MIPMAP_NEAREST",
    "r_ext_max_anisotropy": "4",
    "com_hunkMegs": "192",
}
for k, want in want_existing.items():
    if k not in existing or existing[k][1] != want:
        got = existing.get(k, ("", "<missing>"))[1]
        sys.exit(f"existing q3config.cfg clobbered: {k}='{got}', expected '{want}'")

mod_fresh = parse_cvars(sys.argv[2])
for k, want in (
    ("ui_cdkeychecked", "1"),
    ("r_fovAspectAdjust", "1"),
    ("r_picmip", "0"),
    ("r_vertexLight", "0"),
    ("r_fastsky", "0"),
    ("r_overBrightBits", "1"),
    ("r_ext_multisample", "4"),
    ("cg_fov", "110"),
    ("cg_trueLightning", "1"),
    ("cg_enemyModel", "tankjr/pm"),
    ("cg_enemyColors", "iiiii"),
    ("cg_forceColors", "1"),
    ("cg_teamRails", "2"),
    ("model", "sarge"),
    ("headmodel", "sarge"),
    ("cg_predictItems", "0"),
    ("cg_smoothClients", "0"),
    ("cg_crosshairSize", "20"),
    ("cg_drawTimer", "1"),
):
    if k not in mod_fresh or mod_fresh[k][1] != want:
        got = mod_fresh.get(k, ("", "<missing>"))[1]
        sys.exit(f"fresh mod launch missing default: {k}='{got}', expected '{want}'")
if mod_fresh.get("cg_forceModel", ("", ""))[1] == "1":
    sys.exit("fresh mod launch must not set cg_forceModel=1")

mod_inherit = parse_cvars(sys.argv[3])
for k, want in (
    ("cg_fov", "115"),
    ("model", "sarge"),
    ("headmodel", "sarge"),
    ("cg_enemyModel", "keel/pm"),
    ("cg_enemyColors", "4444"),
    ("cg_forceColors", "0"),
    ("cg_teamRails", "0"),
    ("ui_cdkeychecked", "1"),
    ("r_fovAspectAdjust", "1"),
):
    if k not in mod_inherit or mod_inherit[k][1] != want:
        got = mod_inherit.get(k, ("", "<missing>"))[1]
        sys.exit(f"mod launch clobbered inherited base config: {k}='{got}', expected '{want}'")

print("existing/mod config preservation OK: 30 user cvars preserved, fresh mod seeded, inherited mod preserved")
PY

  say "defaults-check 4/5: Hor+ widescreen FOV projection (r_fovAspectAdjust 1 vs 0, 16:9, 16:10, 4:3, zoom, 160-deg clamp, RDF_NOWORLDMODEL)"
  local fov_case fov_name fov_w fov_h fov_adj fov_in fov_exp_x fov_exp_y fov_need_wide_hud fov_dir fov_log
  for fov_case in \
    "16x9_on:1280:720:1:90:106.26:73.74:0" \
    "16x9_fov110:1280:720:1:110:124.59:93.93:0" \
    "16x9_off:1280:720:0:90:90.00:58.72:0" \
    "16x10_on:1440:900:1:90:100.39:73.74:0" \
    "4x3_on:800:600:1:90:90.00:73.74:0" \
    "zoom_16x9:1280:720:1:22.5:29.71:16.97:0" \
    "clamp_32x9:2560:720:1:140:160.00:115.83:1"; do
    local -a fparts=(${(s/:/)fov_case})
    fov_name=$fparts[1]
    fov_w=$fparts[2]
    fov_h=$fparts[3]
    fov_adj=$fparts[4]
    fov_in=$fparts[5]
    fov_exp_x=$fparts[6]
    fov_exp_y=$fparts[7]
    fov_need_wide_hud=$fparts[8]
    fov_dir="$droot/fov-$fov_name"
    fov_log="$LOGS/q3-native-defaults-fov-${fov_name}.log"
    rm -rf "$fov_dir"
    mkdir -p "$fov_dir/$Q3N_FIXTURE_GAME"
    cat >"$fov_dir/$Q3N_FIXTURE_GAME/q3m_fov_probe.cfg" <<'CFG'
devmap q3m_box
wait 20
quit
CFG
    run_q3_defaults_probe "$limit" "$fov_dir" "$fov_log" --preserve-home --debug \
      +set r_mode -1 +set r_customwidth "$fov_w" +set r_customheight "$fov_h" +set r_fullscreen 0 \
      +set r_fovAspectAdjust "$fov_adj" +set cg_fov "$fov_in" +exec q3m_fov_probe.cfg
    python3 -B - "$fov_log" "$fov_name" "$fov_w" "$fov_h" "$fov_adj" "$fov_exp_x" "$fov_exp_y" "$fov_need_wide_hud" <<'PY' || { tail -40 "$fov_log" >&2; die "Hor+ FOV check failed for $fov_name: $fov_log"; }
import re, sys

log_path, name, want_w, want_h, want_adj, exp_x, exp_y, need_wide_hud = (
    sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]),
    int(sys.argv[5]), float(sys.argv[6]), float(sys.argv[7]), int(sys.argv[8])
)
pat = re.compile(
    r"\[q3m-fov\] world=([01]) adjust=([01]) viewport=(\d+)x(\d+) "
    r"in=([0-9.]+)x([0-9.]+) out=([0-9.]+)x([0-9.]+)"
)
world_hits = []
hud_hits = []
for line in open(log_path, errors="replace"):
    m = pat.search(line)
    if not m:
        continue
    rec = (
        int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4)),
        float(m.group(5)), float(m.group(6)), float(m.group(7)), float(m.group(8)),
    )
    if rec[0] == 1:
        world_hits.append(rec)
    else:
        hud_hits.append(rec)

if not world_hits:
    sys.exit(f"{name}: no [q3m-fov] world=1 trace logged")
_, adj, w, h, in_x, in_y, out_x, out_y = world_hits[-1]
if adj != want_adj or w != want_w or h != want_h:
    sys.exit(f"{name}: unexpected viewport/adjust: adj={adj} {w}x{h}")
if abs(out_x - exp_x) > 0.05 or abs(out_y - exp_y) > 0.05:
    sys.exit(f"{name}: got out={out_x:.2f}x{out_y:.2f}, expected {exp_x:.2f}x{exp_y:.2f}")

if not hud_hits:
    sys.exit(f"{name}: no [q3m-fov] world=0 (RDF_NOWORLDMODEL) trace logged")
saw_wide_hud = False
for _, _, hw, hh, hin_x, hin_y, hout_x, hout_y in hud_hits:
    if abs(hout_x - hin_x) > 0.01 or abs(hout_y - hin_y) > 0.01:
        sys.exit(f"{name}: RDF_NOWORLDMODEL modified ({hw}x{hh}): in={hin_x:.2f}x{hin_y:.2f} out={hout_x:.2f}x{hout_y:.2f}")
    if hh > 0 and (hw / hh) > (4.0 / 3.0) + 0.01:
        saw_wide_hud = True
if need_wide_hud and not saw_wide_hud:
    sys.exit(f"{name}: expected widescreen (>4:3) RDF_NOWORLDMODEL viewport to verify guard")
print(f"Hor+ FOV OK ({name}): {w}x{h} adjust={adj} in={in_x:.2f}x{in_y:.2f} -> out={out_x:.2f}x{out_y:.2f} (RDF_NOWORLDMODEL untouched)")
PY
  done

  say "defaults-check 5/5: 4K legacy UI_DrawPlayer FOV/vieworg fix and FS_GetModList non-duplicate gating"
  [[ -x "$Q3N_TOOLS/q3lcc" && -x "$Q3N_TOOLS/q3asm" && -f "$Q3N_IOQ3_SRC/code/ui/ui_syscalls.asm" ]] || \
    die "qvm tools missing in $Q3N_TOOLS: run scripts/q3-native.zsh fixture"
  local probe_dir="$droot/ui-probe"
  local probe_home="$droot/ui-probe-home"
  local probe_c="$probe_dir/ui_probe.c"
  local probe_asm="$probe_dir/ui_probe.asm"
  local probe_qvm="$probe_dir/ui.qvm"
  rm -rf "$probe_dir" "$probe_home"
  mkdir -p "$probe_dir" "$probe_home/q3m_osp_like" "$probe_home/q3m_ta_like" "$probe_home/missionpack" "$probe_home/q3m_loose/ui"
  print '{}' >"$probe_home/q3m_loose/ui/menus.txt"
  cat >"$probe_c" <<'EOF'
#define UI_API_VERSION 6
#define UI_GETAPIVERSION 0
#define UI_INIT 1
#define UI_REFRESH 5
#define UI_IS_FULLSCREEN 6
#define UI_SET_ACTIVE_MENU 7
#define KEYCATCH_UI 2
#define RDF_NOWORLDMODEL 1

typedef float vec3_t[3];
typedef int qhandle_t;
typedef int qboolean;
typedef unsigned char byte;

typedef struct {
	int reType;
	int renderfx;
	qhandle_t hModel;
	vec3_t lightingOrigin;
	float shadowPlane;
	vec3_t axis[3];
	qboolean nonNormalizedAxes;
	float origin[3];
	int frame;
	float oldorigin[3];
	int oldframe;
	float backlerp;
	int skinNum;
	qhandle_t customSkin;
	qhandle_t customShader;
	byte shaderRGBA[4];
	float shaderTexCoord[2];
	float shaderTime;
	float radius;
	float rotation;
} refEntity_t;

typedef struct {
	int x, y, width, height;
	float fov_x, fov_y;
	vec3_t vieworg;
	vec3_t viewaxis[3];
	int time;
	int rdflags;
	byte areamask[32];
	char text[8][32];
} refdef_t;

extern void trap_Print( const char *string );
extern float trap_Cvar_VariableValue( const char *name );
extern int trap_FS_GetFileList( const char *path, const char *extension, char *listbuf, int bufsize );
extern qhandle_t trap_R_RegisterModel( const char *name );
extern void trap_R_ClearScene( void );
extern void trap_R_AddRefEntityToScene( const refEntity_t *re );
extern void trap_R_RenderScene( const refdef_t *fd );
extern void trap_Key_SetCatcher( int catcher );
extern void *memset( void *dest, int c, unsigned int count );

static int s_ran = 0;
static qhandle_t s_model = 0;

static void dump_modlist( void );
static void probe_scene( const char *tag, int w, int h, float fx, float fy, float vx, int rot, int addModel );

int vmMain( int command, int arg0, int arg1, int arg2, int arg3, int arg4, int arg5, int arg6, int arg7, int arg8, int arg9, int arg10, int arg11 ) {
	(void)arg0; (void)arg1; (void)arg2; (void)arg3; (void)arg4; (void)arg5;
	(void)arg6; (void)arg7; (void)arg8; (void)arg9; (void)arg10; (void)arg11;

	switch ( command ) {
	case UI_GETAPIVERSION:
		return UI_API_VERSION;
	case UI_INIT:
		s_model = trap_R_RegisterModel( "models/players/sarge/lower.md3" );
		dump_modlist();
		trap_Key_SetCatcher( KEYCATCH_UI );
		return 0;
	case UI_SET_ACTIVE_MENU:
		trap_Key_SetCatcher( KEYCATCH_UI );
		return 0;
	case UI_REFRESH:
		if ( !s_ran ) {
			s_ran = 1;
			probe_scene( "legacy_4k_202", 1440, 2520, 202.0f, 192.67f, 0.0f, 0, (int)trap_Cvar_VariableValue( "q3m_addModel" ) );
			probe_scene( "ioq3_4k_45", 1440, 2520, 45.0f, 71.87f, 0.0f, 0, 0 );
			probe_scene( "hud_head_30", 216, 216, 30.0f, 30.0f, 0.0f, 0, 0 );
			probe_scene( "banner_60", 3840, 2160, 60.0f, 35.98f, 0.0f, 0, 0 );
			probe_scene( "tan_zero_360", 2560, 2520, 360.0f, 90.0f, 0.0f, 0, 0 );
			probe_scene( "nonzero_vieworg", 1440, 2520, 202.0f, 192.67f, 1.0f, 0, 0 );
			probe_scene( "nonidentity_axis", 1440, 2520, 202.0f, 192.50f, 0.0f, 1, 0 );
		}
		return 0;
	case UI_IS_FULLSCREEN:
		return 1;
	default:
		return 0;
	}
}

static char *p_str( char *dst, const char *src ) {
	while ( *src ) {
		*dst++ = *src++;
	}
	*dst = '\0';
	return dst;
}

static char *p_int( char *dst, int v ) {
	char tmp[16];
	int n = 0;
	if ( v < 0 ) {
		*dst++ = '-';
		v = -v;
	}
	do {
		tmp[n++] = (char)( '0' + ( v % 10 ) );
		v /= 10;
	} while ( v > 0 );
	while ( n > 0 ) {
		*dst++ = tmp[--n];
	}
	*dst = '\0';
	return dst;
}

static void dump_modlist( void ) {
	char buf[2048];
	char line[256];
	char *p;
	char *dirptr;
	char *descptr;
	int n, i;

	n = trap_FS_GetFileList( "$modlist", "", buf, sizeof( buf ) );
	p = p_str( line, "[q3m-modlist] count=" );
	p = p_int( p, n );
	p_str( p, "\n" );
	trap_Print( line );

	dirptr = buf;
	for ( i = 0; i < n; i++ ) {
		int dlen = 0;
		while ( dirptr[dlen] ) {
			dlen++;
		}
		descptr = dirptr + dlen + 1;
		p = p_str( line, "[q3m-modlist] idx=" );
		p = p_int( p, i );
		p = p_str( p, " dir=" );
		p = p_str( p, dirptr );
		p = p_str( p, " desc=" );
		p = p_str( p, descptr );
		p_str( p, "\n" );
		trap_Print( line );
		while ( *descptr ) {
			descptr++;
		}
		dirptr = descptr + 1;
	}
}

static void probe_scene( const char *tag, int w, int h, float fx, float fy, float vx, int rot, int addModel ) {
	refdef_t fd;
	refEntity_t ent;
	char line[128];
	char *p;

	memset( &fd, 0, sizeof( fd ) );
	fd.rdflags = RDF_NOWORLDMODEL;
	fd.width = w;
	fd.height = h;
	fd.fov_x = fx;
	fd.fov_y = fy;
	fd.vieworg[0] = vx;
	if ( rot ) {
		fd.viewaxis[0][1] = 1.0f;
		fd.viewaxis[1][0] = -1.0f;
		fd.viewaxis[2][2] = 1.0f;
	} else {
		fd.viewaxis[0][0] = 1.0f;
		fd.viewaxis[1][1] = 1.0f;
		fd.viewaxis[2][2] = 1.0f;
	}
	p = p_str( line, "[q3m-uiprobe] case=" );
	p = p_str( p, tag );
	p_str( p, "\n" );
	trap_Print( line );

	trap_R_ClearScene();
	if ( addModel && s_model ) {
		memset( &ent, 0, sizeof( ent ) );
		ent.hModel = s_model;
		ent.origin[0] = -7.62f;
		ent.origin[2] = -4.0f;
		ent.axis[0][0] = 1.0f;
		ent.axis[1][1] = 1.0f;
		ent.axis[2][2] = 1.0f;
		trap_R_AddRefEntityToScene( &ent );
	}
	trap_R_RenderScene( &fd );
}
EOF
  ${Q3N_NICE[@]} "$Q3N_TOOLS/q3lcc" -o "$probe_asm" "$probe_c" >"$LOGS/q3-native-defaults-uiprobe-build.log" 2>&1 || {
    tail -40 "$LOGS/q3-native-defaults-uiprobe-build.log" >&2
    die "failed to compile UI probe QVM"
  }
  ${Q3N_NICE[@]} "$Q3N_TOOLS/q3asm" -o "$probe_qvm" "$probe_asm" "$Q3N_IOQ3_SRC/code/ui/ui_syscalls.asm" \
    >>"$LOGS/q3-native-defaults-uiprobe-build.log" 2>&1 || {
    tail -40 "$LOGS/q3-native-defaults-uiprobe-build.log" >&2
    die "failed to assemble UI probe QVM"
  }
  python3 -B - "$probe_qvm" "$probe_home" <<'PY' || die "failed to package UI probe pk3s"
import sys, zipfile
from pathlib import Path

qvm = Path(sys.argv[1]).read_bytes()
home = Path(sys.argv[2])
for mod, has_menus in (("q3m_osp_like", False), ("q3m_ta_like", True), ("q3m_loose", False), ("missionpack", False)):
    with zipfile.ZipFile(home / mod / "z_probe.pk3", "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("vm/ui.qvm", qvm)
        if has_menus:
            zf.writestr("ui/menus.txt", "{\n  loadMenu { \"ui/main.menu\" }\n}\n")
PY

  local probe_osp_log="$LOGS/q3-native-defaults-uiprobe-osp.log"
  local probe_osp_adj0_log="$LOGS/q3-native-defaults-uiprobe-osp-adj0.log"
  local probe_ta_log="$LOGS/q3-native-defaults-uiprobe-ta.log"
  local probe_mp_log="$LOGS/q3-native-defaults-uiprobe-mp.log"
  local probe_empty_log="$LOGS/q3-native-defaults-uiprobe-empty.log"
  local probe_loose_log="$LOGS/q3-native-defaults-uiprobe-loose.log"
  local probe_stray_log="$LOGS/q3-native-defaults-uiprobe-stray.log"
  local -a preview_args=(
    +set r_mode -1 +set r_customwidth 3840 +set r_customheight 2160 +set r_fullscreen 0
    +set r_ext_multisample 0 +set fs_game q3m_osp_like
  )
  rm -rf "$droot/empty-preview"
  cp -R "$probe_home" "$droot/empty-preview"
  run_q3_defaults_probe "$limit" "$droot/empty-preview" "$probe_empty_log" --preserve-home --debug \
    "${preview_args[@]}" +set r_fovAspectAdjust 1 +set q3m_addModel 0 +wait 5 +quit
  run_q3_defaults_probe "$limit" "$probe_home" "$probe_osp_log" --preserve-home --debug \
    "${preview_args[@]}" +set r_fovAspectAdjust 1 +set q3m_addModel 1 +wait 5 +quit

  run_q3_defaults_probe "$limit" "$probe_home" "$probe_osp_adj0_log" --preserve-home --debug \
    "${preview_args[@]}" +set r_fovAspectAdjust 0 +set q3m_addModel 1 +wait 5 +quit

  run_q3_defaults_probe "$limit" "$probe_home" "$probe_ta_log" --preserve-home \
    +set r_ext_multisample 0 +set fs_game q3m_ta_like +wait 5 +quit

  run_q3_defaults_probe "$limit" "$probe_home" "$probe_mp_log" --preserve-home \
    +set r_ext_multisample 0 +set fs_game missionpack +wait 5 +quit

  run_q3_defaults_probe "$limit" "$probe_home" "$probe_loose_log" --preserve-home \
    +set r_ext_multisample 0 +set fs_game q3m_loose +wait 5 +quit

  mkdir -p "$probe_home/$Q3N_FIXTURE_GAME/ui"
  print '{}' >"$probe_home/$Q3N_FIXTURE_GAME/ui/menus.txt"
  run_q3_defaults_probe "$limit" "$probe_home" "$probe_stray_log" --preserve-home \
    +set r_ext_multisample 0 +set fs_game q3m_osp_like +wait 5 +quit

  python3 -B - "$probe_osp_log" "$probe_osp_adj0_log" "$probe_ta_log" "$probe_mp_log" \
    "$probe_empty_log" "$probe_loose_log" "$probe_stray_log" "$Q3N_FIXTURE_GAME" <<'PY' || { tail -40 "$probe_osp_log" >&2; die "4K legacy UI_DrawPlayer / FS_GetModList verification failed"; }
import re, sys

osp_log, adj0_log, ta_log, mp_log, empty_log, loose_log, stray_log, basegame = sys.argv[1:]

def parse_uiprobe(path):
    cases = {}
    cur = None
    fov_re = re.compile(
        r"\[q3m-fov\] world=([01]) adjust=([01]) viewport=(\d+)x(\d+) "
        r"in=([-0-9.]+)x([-0-9.]+) out=([-0-9.]+)x([-0-9.]+)(?: vieworg_dx=([-0-9.]+))?"
    )
    for line in open(path, errors="replace"):
        m_case = re.search(r"\[q3m-uiprobe\] case=(\S+)", line)
        if m_case:
            cur = m_case.group(1)
            continue
        m_fov = fov_re.search(line)
        if m_fov and cur and cur not in cases:
            cases[cur] = (
                int(m_fov.group(1)), int(m_fov.group(2)),
                int(m_fov.group(3)), int(m_fov.group(4)),
                float(m_fov.group(5)), float(m_fov.group(6)),
                float(m_fov.group(7)), float(m_fov.group(8)),
                float(m_fov.group(9)) if m_fov.group(9) is not None else None,
            )
    return cases

def parse_modlist(path):
    entries = []
    for line in open(path, errors="replace"):
        m = re.search(r"\[q3m-modlist\] idx=(\d+) dir=(\S+) desc=(.+)$", line.rstrip("\r\n"))
        if m:
            entries.append((int(m.group(1)), m.group(2), m.group(3)))
    return entries

for label, log_path in (("adj=1", osp_log), ("adj=0", adj0_log)):
    cases = parse_uiprobe(log_path)
    want_cases = (
        "legacy_4k_202", "ioq3_4k_45", "hud_head_30", "banner_60",
        "tan_zero_360", "nonzero_vieworg", "nonidentity_axis",
    )
    for cname in want_cases:
        if cname not in cases:
            sys.exit(f"{label}: missing [q3m-fov] line for case '{cname}'")

    w, adj, vw, vh, inx, iny, outx, outy, dx = cases["legacy_4k_202"]
    if w != 0 or vw != 1440 or vh != 2520:
        sys.exit(f"{label}: legacy_4k_202 unexpected metadata: world={w} {vw}x{vh}")
    if abs(outx - 45.00) > 0.05 or abs(outy - 71.87) > 0.05:
        sys.exit(f"{label}: legacy_4k_202 got out={outx:.2f}x{outy:.2f}, expected 45.00x71.87")
    if dx is None or abs(dx - (-102.26)) > 0.10:
        sys.exit(f"{label}: legacy_4k_202 got vieworg_dx={dx}, expected -102.26")

    for noop_name in ("ioq3_4k_45", "hud_head_30", "banner_60", "tan_zero_360", "nonzero_vieworg", "nonidentity_axis"):
        _, _, _, _, nix, niy, nox, noy, ndx = cases[noop_name]
        if ndx is not None or abs(nox - nix) > 0.01 or abs(noy - niy) > 0.01:
            sys.exit(f"{label}: {noop_name} was modified: in={nix:.2f}x{niy:.2f} out={nox:.2f}x{noy:.2f} dx={ndx}")

def preview_stats(path):
    text = open(path, errors="replace").read()
    match = re.search(r"(?:q3mtl-null shutdown:|q3mtl: shutdown complete) [^\n]*\bframes=(\d+) draws=(\d+)", text)
    if not match or "legacy_4k_202" not in parse_uiprobe(path):
        sys.exit(f"missing 4K preview or draw count in {path}")
    return int(match.group(1)), int(match.group(2))

frames, model = preview_stats(osp_log)
empty_frames, empty = preview_stats(empty_log)
if frames != empty_frames:
    sys.exit(f"legacy_4k_202 frame counts differ: {frames} vs {empty_frames}")
if model <= empty:
    sys.exit(f"legacy_4k_202 MD3 added no draws: addModel=1 {model}, addModel=0 {empty}")
print(f"legacy_4k_202 MD3 draws: addModel=1 {model}, addModel=0 {empty}")

for label, path in (("q3m_osp_like", osp_log), ("stray basegame ui/menus.txt", stray_log)):
    entries = parse_modlist(path)
    if not entries:
        sys.exit(f"{label} modlist unexpectedly empty")
    for _, d, desc in entries:
        if d.lower() == basegame.lower() or desc == "Quake III Arena":
            sys.exit(f"{label} must NOT prepend base game, got entry ({d!r}, {desc!r})")

for label, path in (("q3m_ta_like", ta_log), ("missionpack", mp_log), ("q3m_loose", loose_log)):
    entries = parse_modlist(path)
    if not entries or entries[0] != (0, basegame, "Quake III Arena"):
        sys.exit(f"{label} must prepend (0, {basegame!r}, 'Quake III Arena'), got {entries[:2]}")

print(
    f"4K UI_DrawPlayer + FS_GetModList OK: legacy 202->45.00x71.87 (vieworg_dx=-102.26), "
    "6 no-op guards clean, OSP clean with and without stray basegame menus, "
    "basegame prepended for packed menus, loose menus and missionpack"
)
PY

  rm -rf "$droot"
  say "defaults-check passed (quiet startup console + authentic Q3/Protocol 68 + Hor+ FOV + 4K legacy UI + modlist + competitive first-run defaults)"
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
file_mtime_human() {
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
tree_bytes() {
  local -a sizes; local -i sum=0; local s
  [[ -d "$1" ]] || { print 0; return 0; }
  zstat -A sizes +size -- "$1"/**/*(.DN) 2>/dev/null || true
  for s in $sizes; do sum+=s; done
  print -r -- $sum
}
kv_get() { [[ -f "$1" ]] && sed -n "s/^$2=//p" "$1" | tail -1 || true; }
kv_set() {
  local file=$1 key=$2 val=$3
  mkdir -p "${file:h}"
  { [[ ! -f "$file" ]] || grep -v "^$key=" "$file" || true; [[ -z "$val" ]] || print -r -- "$key=$val"; } >"$file.new"
  mv -f "$file.new" "$file"
}
conf_get() { kv_get "$Q3N_SOURCE_CONF" "$1"; }
conf_set() { kv_set "$Q3N_SOURCE_CONF" "$1" "$2"; }

q3_running() {
  local a="$Q3N_APP/Contents/MacOS/$Q3N_CLIENT_EXE" b="$Q3N_CLIENT_BIN"
  [[ -n "$(ps -axww -o command= 2>/dev/null | awk -v a="$a" -v b="$b" 'index($0, a) == 1 || index($0, b) == 1' || true)" ]]
}

mod_id_valid() {
  local id=${1:-}
  [[ -n "$id" && "$id" != *..* && "$id" != */* && "$id" == [A-Za-z0-9][A-Za-z0-9._-]# ]]
}

mod_display_name() {
  local id=${1:-} raw word out=""
  case "${(L)id}" in
    baseq3)        print -r -- "Quake III Arena" ;;
    missionpack)   print -r -- "Team Arena" ;;
    cpma)          print -r -- "CPMA" ;;
    osp)           print -r -- "OSP" ;;
    defrag)        print -r -- "DeFRaG" ;;
    threewave)     print -r -- "Threewave CTF" ;;
    excessiveplus) print -r -- "Excessive Plus" ;;
    freeze)        print -r -- "FreezeTag" ;;
    *)
      raw=${id//[_-]/ }
      for word in ${=raw}; do
        out+="${out:+ }${(U)word[1]}${word[2,-1]}"
      done
      print -r -- "${out:-$id}" ;;
  esac
}

pref_default() {
  case "$1" in
    fps)           print -r -- 125 ;;
    metal_hud)     print -r -- 0 ;;
    skip_launcher) print -r -- 0 ;;
    debug_logging) print -r -- 0 ;;
    mod)           print -r -- baseq3 ;;
    *)             return 1 ;;
  esac
}
pref_valid() {
  case "$1" in
    fps)                                   [[ "$2" == (125|0) ]] ;;
    metal_hud|skip_launcher|debug_logging) [[ "$2" == (0|1) ]] ;;
    mod)                                   mod_id_valid "$2" ;;
    *)                                     return 1 ;;
  esac
}
pref_get() {
  local key=$1 val
  pref_default "$key" >/dev/null || die "unknown preference key: $key (expected fps, metal_hud, skip_launcher, debug_logging, or mod)"
  val=$(kv_get "$Q3N_PREFS_CONF" "$key")
  if [[ "$key" == fps && "$val" == 250 ]]; then
    print -r -- 125
  elif [[ -n "$val" ]] && pref_valid "$key" "$val"; then
    print -r -- "$val"
  else
    pref_default "$key"
  fi
}
cmd_prefs() {
  local sub=${1:-get} arg k v
  local -a keys=() vals=()
  local -i i
  shift 2>/dev/null || true
  case "$sub" in
    get)
      if (( $# == 0 )); then
        print -r -- "fps=$(pref_get fps)"
        print -r -- "metal_hud=$(pref_get metal_hud)"
        print -r -- "skip_launcher=$(pref_get skip_launcher)"
        print -r -- "debug_logging=$(pref_get debug_logging)"
        print -r -- "mod=$(pref_get mod)"
      elif (( $# == 1 )); then
        pref_get "$1"
      else
        die "usage: q3-native.zsh prefs [get [key] | set key=val ...]"
      fi ;;
    set)
      (( $# >= 1 )) || die "usage: q3-native.zsh prefs set key=val ..."
      if (( $# == 2 )) && [[ "$1" != *=* ]]; then
        keys=("$1"); vals=("$2")
      else
        for arg in "$@"; do
          [[ "$arg" == *=* ]] || die "usage: q3-native.zsh prefs set key=val ..."
          keys+=("${arg%%=*}")
          vals+=("${arg#*=}")
        done
      fi
      for (( i = 1; i <= $#keys; i++ )); do
        k=$keys[i]; v=$vals[i]
        pref_default "$k" >/dev/null || die "unknown preference key: $k (expected fps, metal_hud, skip_launcher, debug_logging, or mod)"
        pref_valid "$k" "$v" || die "invalid value '$v' for preference $k"
      done
      for (( i = 1; i <= $#keys; i++ )); do
        kv_set "$Q3N_PREFS_CONF" "$keys[i]" "$vals[i]"
      done ;;
    *)
      die "usage: q3-native.zsh prefs [get [key] | set key=val ...]" ;;
  esac
}
cmd_set_pref() {
  local key=$1 val=${2:-}
  [[ -n "$val" ]] || die "missing value for $key"
  pref_valid "$key" "$val" || die "invalid value '$val' for $key"
  kv_set "$Q3N_PREFS_CONF" "$key" "$val"
}

zip_complete() {
  local f=$1
  [[ -f "$f" ]] || return 1
  (( $(file_size "$f") >= 22 )) || return 1
  [[ "$(LC_ALL=C head -c 4 "$f" 2>/dev/null)" == $'PK\x03\x04' ]] || return 1
  [[ -n "$(LC_ALL=C tail -c 65557 "$f" 2>/dev/null | LC_ALL=C grep -a -o -F $'PK\x05\x06' || true)" ]]
}

dir_has_temp_files() {
  local d=$1 f
  [[ -d "$d" ]] || return 1
  for f in "$d"/*.(#i)(part|tmp|download|downloading)(N.); do
    return 0
  done
  return 1
}

depot_has_temp_files() {
  local d=$1 sub
  dir_has_temp_files "$d" && return 0
  for sub in "$d"/(#i)baseq3(N/); do
    dir_has_temp_files "$sub" && return 0
  done
  return 1
}

ta_depot_has_temp_files() {
  local d=$1 sub
  dir_has_temp_files "$d" && return 0
  for sub in "$d"/(#i)missionpack(N/); do
    dir_has_temp_files "$sub" && return 0
  done
  return 1
}

find_baseq3_dir() {
  local p=${1%/} sub f
  if [[ -f "$p" && "${(L)p:t}" == pak[0-8].pk3 ]]; then
    print -r -- "${p:h:A}"
    return 0
  fi
  [[ -d "$p" ]] || return 0
  for sub in "$p"/(#i)baseq3(N/); do
    for f in "$sub"/(#i)pak[0-8].pk3(N.) "$sub"/*.(#i)(part|tmp|download|downloading)(N.); do
      print -r -- "${sub:A}"
      return 0
    done
  done
  for f in "$p"/(#i)pak[0-8].pk3(N.); do
    print -r -- "${p:A}"
    return 0
  done
  for sub in "$p"/(#i)baseq3(N/); do
    print -r -- "${sub:A}"
    return 0
  done
  return 0
}

find_missionpack_dir() {
  local p=${1%/} allow_flat=${2:-0} sub f
  if [[ -f "$p" && "${(L)p:t}" == pak[0-3].pk3 ]]; then
    print -r -- "${p:h:A}"
    return 0
  fi
  [[ -d "$p" ]] || return 0
  for sub in "$p"/(#i)missionpack(N/); do
    print -r -- "${sub:A}"
    return 0
  done
  if [[ "${(L)p:t}" == missionpack ]]; then
    print -r -- "${p:A}"
    return 0
  fi
  if (( allow_flat )); then
    for f in "$p"/(#i)pak[0-3].pk3(N.) "$p"/*.(#i)(part|tmp|download|downloading)(N.); do
      print -r -- "${p:A}"
      return 0
    done
  fi
  return 0
}

origin_dir_from_baseq3() {
  local d=${1:A}
  if [[ "${(L)d:t}" == baseq3 ]]; then
    print -r -- "${d:h}"
  else
    print -r -- "$d"
  fi
}

source_label_for_path() {
  local p=${1:-} fallback=${2:-Existing Quake III Arena folder} rest=""
  case "$p" in
    */CrossOver/Bottles/*)
      rest=${p#*/CrossOver/Bottles/}
      rest=${rest%%/*}
      [[ -n "$rest" ]] && print -r -- "CrossOver ($rest)" || print -r -- "CrossOver" ;;
    *"/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/"*|*"/Steam/steamapps/"*)
      if [[ "$p" == *"/drive_c/"* ]]; then
        print -r -- "$fallback"
      else
        print -r -- "Steam (macOS)"
      fi ;;
    *)
      print -r -- "$fallback" ;;
  esac
}

probe_paks() {
  local dir=$1 max_idx=$2 i f sz mt
  local -a missing=() invalid=()
  PROBED_VALID=0
  PROBED_PRESENT=0
  PROBED_INVALID=0
  PROBED_BYTES=0
  PROBED_MTIME=0
  PROBED_MISSING=""
  PROBED_INVALID_LIST=""
  PROBED_PATHS=()
  [[ -n "$dir" && -d "$dir" ]] || return 1
  for (( i = 0; i <= max_idx; i++ )); do
    f=("$dir"/(#i)pak${i}.pk3(N.[1]))
    if (( $#f )); then
      PROBED_PRESENT=$((PROBED_PRESENT + 1))
      sz=$(file_size "$f[1]")
      PROBED_BYTES=$((PROBED_BYTES + sz))
      mt=$(file_mtime "$f[1]")
      (( mt <= PROBED_MTIME )) || PROBED_MTIME=$mt
      if zip_complete "$f[1]"; then
        PROBED_VALID=$((PROBED_VALID + 1))
        PROBED_PATHS[$((i + 1))]="$f[1]"
      else
        PROBED_PATHS[$((i + 1))]=""
        PROBED_INVALID=$((PROBED_INVALID + 1))
        missing+=("pak${i}.pk3(invalid)")
        invalid+=("pak${i}.pk3(invalid)")
      fi
    else
      PROBED_PATHS[$((i + 1))]=""
      missing+=("pak${i}.pk3")
    fi
  done
  PROBED_MISSING="${(j:, :)missing}"
  PROBED_INVALID_LIST="${(j:, :)invalid}"
  return 0
}

has_data() {
  local d=${1:-} i
  [[ -n "$d" && -d "$d/baseq3" ]] || return 1
  for (( i = 0; i <= 8; i++ )); do
    zip_complete "$d/baseq3/pak${i}.pk3" || return 1
  done
  return 0
}

has_missionpack() {
  local d=${1:-} i f
  [[ -n "$d" && -d "$d/missionpack" ]] || return 1
  zip_complete "$d/missionpack/pak0.pk3" || return 1
  for (( i = 1; i <= 3; i++ )); do
    f="$d/missionpack/pak${i}.pk3"
    if [[ -e "$f" || -L "$f" ]]; then
      zip_complete "$f" || return 1
    fi
  done
  return 0
}

count_valid_paks() {
  local d=${1:-} sub=$2 max_idx=$3 i n=0
  [[ -n "$d" && -d "$d/$sub" ]] || { print 0; return 0; }
  for (( i = 0; i <= max_idx; i++ )); do
    zip_complete "$d/$sub/pak${i}.pk3" && n=$((n + 1))
  done
  print -r -- "$n"
}

manifest_ready_state() {
  local mf=$1 flags
  [[ -f "$mf" ]] || { print -r -- none; return 0; }
  flags=$(sed -n 's/^[[:space:]]*"StateFlags"[[:space:]]*"\([0-9]*\)".*/\1/p' "$mf" | head -1)
  [[ "$flags" == <-> ]] || { print -r -- none; return 0; }
  if (( (flags & 4) && ! (flags & (256|1024|131072|524288|1048576|2097152|4194304)) )); then
    print -r -- ready
  else
    print -r -- downloading
  fi
}

probe_q3_depot_dir() {
  local d=$1 bdir=""
  local PROBED_VALID=0 PROBED_PRESENT=0 PROBED_INVALID=0 PROBED_BYTES=0 PROBED_MTIME=0 PROBED_MISSING="" PROBED_INVALID_LIST=""
  local -a PROBED_PATHS=()
  DEPOT_IS=absent DEPOT_PAKS=0 DEPOT_BYTES=0 DEPOT_MTIME=0 DEPOT_HAS_TEMP=0 DEPOT_MISSING=""
  [[ -n "$d" && -d "$d" ]] || return 1
  bdir=$(find_baseq3_dir "$d")
  if [[ -n "$bdir" ]]; then
    probe_paks "$bdir" 8 || true
    DEPOT_BYTES=$PROBED_BYTES
    DEPOT_MTIME=$PROBED_MTIME
    DEPOT_MISSING=$PROBED_MISSING
  fi
  if depot_has_temp_files "$d"; then
    DEPOT_HAS_TEMP=1
  else
    DEPOT_PAKS=$PROBED_VALID
  fi
  if (( ! DEPOT_HAS_TEMP && DEPOT_PAKS == 9 )); then
    DEPOT_IS=found
  elif (( PROBED_PRESENT > 0 || DEPOT_HAS_TEMP )); then
    DEPOT_IS=downloading
  fi
  return 0
}

resolve_q3_steam_depot() {
  if (( Q3N_STEAM_DEPOT_EXPLICIT )); then
    print -r -- "$Q3N_STEAM_DEPOT"
    return 0
  fi
  [[ -n "${HOME:-}" ]] || { print -r -- ""; return 0; }
  local appbundle="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2200/depot_2201"
  local flat="$HOME/Library/Application Support/Steam/steamapps/content/app_2200/depot_2201"
  local -a candidates=("$appbundle" "$flat")
  local cand best=""
  local -i best_rank=-1 best_score=-1 rank score
  local DEPOT_IS DEPOT_PAKS DEPOT_BYTES DEPOT_MTIME DEPOT_HAS_TEMP DEPOT_MISSING
  for cand in "${candidates[@]}"; do
    probe_q3_depot_dir "$cand" || continue
    if [[ "$DEPOT_IS" == found ]]; then
      rank=2; score=$DEPOT_MTIME
    elif [[ "$DEPOT_IS" == downloading ]]; then
      rank=1; score=$DEPOT_BYTES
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
    print -r -- "$flat"
  fi
}

depot_state() {
  DEPOT_DIR=$(resolve_q3_steam_depot)
  probe_q3_depot_dir "$DEPOT_DIR" || true
}

probe_ta_dir() {
  local d=$1 allow_flat=${2:-1} mdir="" item=""
  local PROBED_VALID=0 PROBED_PRESENT=0 PROBED_INVALID=0 PROBED_BYTES=0 PROBED_MTIME=0 PROBED_MISSING="" PROBED_INVALID_LIST=""
  local -a PROBED_PATHS=() ta_issues=()
  TA_IS=absent TA_PAKS=0 TA_BYTES=0 TA_MTIME=0 TA_HAS_TEMP=0 TA_MISSING="" TA_RESOLVED=""
  [[ -n "$d" && ( -d "$d" || -f "$d" ) ]] || return 1
  mdir=$(find_missionpack_dir "$d" "$allow_flat")
  if [[ -n "$mdir" ]]; then
    TA_RESOLVED="$mdir"
    probe_paks "$mdir" 3 || true
    TA_BYTES=$PROBED_BYTES
    TA_MTIME=$PROBED_MTIME
    if [[ -z "${PROBED_PATHS[1]:-}" ]]; then
      if [[ ", $PROBED_INVALID_LIST," == *", pak0.pk3(invalid),"* ]]; then
        ta_issues+=("pak0.pk3(invalid)")
      else
        ta_issues+=("pak0.pk3")
      fi
    fi
    if [[ -n "$PROBED_INVALID_LIST" ]]; then
      for item in ${(s:, :)PROBED_INVALID_LIST}; do
        [[ "$item" == "pak0.pk3(invalid)" ]] || ta_issues+=("$item")
      done
    fi
    TA_MISSING="${(j:, :)ta_issues}"
  fi
  if { (( allow_flat )) && ta_depot_has_temp_files "$d"; } || { [[ -n "$mdir" ]] && dir_has_temp_files "$mdir"; }; then
    TA_HAS_TEMP=1
  else
    TA_PAKS=$PROBED_VALID
  fi
  if (( ! TA_HAS_TEMP && PROBED_INVALID == 0 )) && [[ -n "${PROBED_PATHS[1]:-}" ]]; then
    TA_IS=found
  elif (( PROBED_PRESENT > 0 || TA_HAS_TEMP )); then
    TA_IS=downloading
  fi
  return 0
}

resolve_ta_steam_depot() {
  if (( Q3N_STEAM_TA_DEPOT_EXPLICIT )); then
    print -r -- "$Q3N_STEAM_TA_DEPOT"
    return 0
  fi
  [[ -n "${HOME:-}" ]] || { print -r -- ""; return 0; }
  local appbundle="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2350/depot_2351"
  local flat="$HOME/Library/Application Support/Steam/steamapps/content/app_2350/depot_2351"
  local -a candidates=("$appbundle" "$flat")
  local cand best=""
  local -i best_rank=-1 best_score=-1 rank score
  local TA_IS TA_PAKS TA_BYTES TA_MTIME TA_HAS_TEMP TA_MISSING TA_RESOLVED
  for cand in "${candidates[@]}"; do
    probe_ta_dir "$cand" 1 || continue
    if [[ "$TA_IS" == found ]]; then
      rank=2; score=$TA_MTIME
    elif [[ "$TA_IS" == downloading ]]; then
      rank=1; score=$TA_BYTES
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
    print -r -- "$flat"
  fi
}

ta_depot_state() {
  TA_DEPOT_DIR=$(resolve_ta_steam_depot)
  local TA_IS TA_PAKS TA_BYTES TA_MTIME TA_HAS_TEMP TA_MISSING TA_RESOLVED
  probe_ta_dir "$TA_DEPOT_DIR" 1 || true
  TA_DEPOT_IS=${TA_IS:-absent}
  TA_DEPOT_PAKS=${TA_PAKS:-0}
  TA_DEPOT_BYTES=${TA_BYTES:-0}
}

probe_steam_q3_dir() {
  local d=$1 mf="" mstate="none"
  local DEPOT_IS DEPOT_PAKS DEPOT_BYTES DEPOT_MTIME DEPOT_HAS_TEMP DEPOT_MISSING
  STEAM_CAND_IS=absent STEAM_CAND_PAKS=0 STEAM_CAND_BYTES=0 STEAM_CAND_MTIME=0
  [[ -n "$d" && -d "$d" ]] || return 1
  mf="${d:h:h}/appmanifest_2200.acf"
  mstate=$(manifest_ready_state "$mf")
  probe_q3_depot_dir "$d" || true
  STEAM_CAND_PAKS=$DEPOT_PAKS
  STEAM_CAND_BYTES=$DEPOT_BYTES
  STEAM_CAND_MTIME=$DEPOT_MTIME
  if [[ "$mstate" == downloading ]]; then
    STEAM_CAND_IS=downloading
    STEAM_CAND_PAKS=0
  else
    STEAM_CAND_IS=$DEPOT_IS
  fi
  return 0
}

steam_state() {
  local -a candidates=()
  local cand best="" best_is=absent
  local -i best_rank=-1 best_score=-1 rank score best_paks=0
  local STEAM_CAND_IS STEAM_CAND_PAKS STEAM_CAND_BYTES STEAM_CAND_MTIME
  STEAM_IS=absent STEAM_FOUND_DIR="" STEAM_PAKS=0 STEAM_IN_LIVE=0
  if (( Q3N_STEAM_Q3_DIR_EXPLICIT )); then
    [[ -z "$Q3N_STEAM_Q3_DIR" ]] || candidates=("$Q3N_STEAM_Q3_DIR")
  elif [[ -n "${HOME:-}" ]]; then
    candidates=(
      "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/common/Quake 3 Arena"
      "$HOME/Library/Application Support/Steam/steamapps/common/Quake 3 Arena"
    )
  fi
  for cand in "${candidates[@]}"; do
    probe_steam_q3_dir "$cand" || continue
    if [[ "$STEAM_CAND_IS" == found ]]; then
      rank=2; score=$STEAM_CAND_MTIME
    elif [[ "$STEAM_CAND_IS" == downloading ]]; then
      rank=1; score=$STEAM_CAND_BYTES
    else
      rank=0; score=0
    fi
    if (( rank > best_rank || (rank == best_rank && score > best_score) )); then
      best="$cand"
      best_is=$STEAM_CAND_IS
      best_paks=$STEAM_CAND_PAKS
      best_rank=$rank
      best_score=$score
    fi
  done
  if [[ "$best_is" == found || "$best_is" == downloading ]]; then
    STEAM_IS=$best_is
    STEAM_FOUND_DIR="$best"
    STEAM_PAKS=$best_paks
    STEAM_IN_LIVE=1
    return 0
  fi
  if has_data "$Q3N_STEAM_COPY"; then
    STEAM_IS=found
    STEAM_FOUND_DIR="$Q3N_STEAM_COPY"
    STEAM_PAKS=9
    STEAM_IN_LIVE=0
    return 0
  fi
  if [[ -n "$best" ]]; then
    STEAM_FOUND_DIR="$best"
  elif (( Q3N_STEAM_Q3_DIR_EXPLICIT )); then
    STEAM_FOUND_DIR="$Q3N_STEAM_Q3_DIR"
  elif [[ -n "${HOME:-}" ]]; then
    if [[ "$UNAME_S" == Darwin ]]; then
      STEAM_FOUND_DIR="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/common/Quake 3 Arena"
    else
      STEAM_FOUND_DIR="$HOME/Library/Application Support/Steam/steamapps/common/Quake 3 Arena"
    fi
  fi
}

ta_steam_state() {
  local -a candidates=()
  local cand mf mstate best="" best_is=absent
  local -i best_rank=-1 best_score=-1 rank score best_paks=0
  local TA_IS TA_PAKS TA_BYTES TA_MTIME TA_HAS_TEMP TA_MISSING TA_RESOLVED
  TA_STEAM_IS=absent TA_STEAM_DIR="" TA_STEAM_PAKS=0
  if (( Q3N_STEAM_TA_DIR_EXPLICIT )); then
    [[ -z "$Q3N_STEAM_TA_DIR" ]] || candidates=("$Q3N_STEAM_TA_DIR")
  else
    [[ -z "${STEAM_FOUND_DIR:-}" || ! -d "${STEAM_FOUND_DIR:-}" ]] || candidates+=("$STEAM_FOUND_DIR")
    if [[ -n "${HOME:-}" ]]; then
      candidates+=(
        "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/common/Quake 3 Team Arena"
        "$HOME/Library/Application Support/Steam/steamapps/common/Quake 3 Team Arena"
      )
    fi
  fi
  for cand in "${candidates[@]}"; do
    [[ -n "$cand" && -d "$cand" ]] || continue
    probe_ta_dir "$cand" 0 || continue
    if [[ "$cand" == *"Quake 3 Team Arena" ]]; then
      mf="${cand:h:h}/appmanifest_2350.acf"
      mstate=$(manifest_ready_state "$mf")
      if [[ "$mstate" == downloading ]]; then
        TA_IS=downloading
        TA_PAKS=0
      fi
    fi
    if [[ "$TA_IS" == found ]]; then
      rank=2; score=$TA_MTIME
    elif [[ "$TA_IS" == downloading ]]; then
      rank=1; score=$TA_BYTES
    else
      rank=0; score=0
    fi
    if (( rank > best_rank || (rank == best_rank && score > best_score) )); then
      best="${TA_RESOLVED:-$cand}"
      best_is=$TA_IS
      best_paks=$TA_PAKS
      best_rank=$rank
      best_score=$score
    fi
  done
  if [[ "$best_is" == found || "$best_is" == downloading ]]; then
    TA_STEAM_IS=$best_is
    TA_STEAM_DIR="$best"
    TA_STEAM_PAKS=$best_paks
  fi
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

source_dir() {
  case "$1" in
    depot)  print -r -- "$Q3N_DEPOT_COPY" ;;
    steam)  print -r -- "$Q3N_STEAM_COPY" ;;
    folder) print -r -- "$Q3N_IMPORTED" ;;
  esac
}

data_dir() {
  local d chosen=$(conf_get source)
  if [[ -n "${Q3N_DATA:-}" ]]; then has_data "$Q3N_DATA" && print -r -- "$Q3N_DATA"; return 0; fi
  if [[ -n "$chosen" ]]; then d=$(source_dir "$chosen"); has_data "$d" && print -r -- "$d"; return 0; fi
  if has_data "$Q3N_CURRENT"; then print -r -- "$Q3N_CURRENT"; return 0; fi
  if has_data "$Q3N_DEPOT_COPY"; then print -r -- "$Q3N_DEPOT_COPY"; return 0; fi
  if has_data "$Q3N_STEAM_COPY"; then print -r -- "$Q3N_STEAM_COPY"; return 0; fi
  if has_data "$Q3N_IMPORTED"; then print -r -- "$Q3N_IMPORTED"; return 0; fi
  return 0
}

busy_now() {
  local what pid
  [[ -f "$Q3N_BUSY" ]] || return 0
  read -r what pid <"$Q3N_BUSY" || true
  [[ -n "${pid:-}" ]] && kill -0 "$pid" 2>/dev/null && print -r -- "$what"
  return 0
}

point_current() {
  mkdir -p "$Q3N_STORE"
  rm -f "$Q3N_CURRENT.new"
  ln -s "$1" "$Q3N_CURRENT.new"
  if [[ "$UNAME_S" == Darwin ]]; then
    /bin/mv -f -h "$Q3N_CURRENT.new" "$Q3N_CURRENT" 2>/dev/null || true
  else
    mv -f -T "$Q3N_CURRENT.new" "$Q3N_CURRENT" 2>/dev/null || true
  fi
  if [[ -L "$Q3N_CURRENT.new" || "$(readlink "$Q3N_CURRENT" 2>/dev/null)" != "$1" ]]; then
    zmodload -F zsh/files b:zf_ln
    zf_ln -s -f -h "$1" "$Q3N_CURRENT"
    rm -f "$Q3N_CURRENT.new"
  fi
  [[ "$(readlink "$Q3N_CURRENT")" == "$1" ]] || die "the link $Q3N_CURRENT could not be set"
}

copy_in() {
  if [[ "$UNAME_S" == Darwin ]]; then cp -c "$1" "$2" 2>/dev/null || cp "$1" "$2"
  else cp --reflink=auto "$1" "$2"; fi
}

folder_verdict() {
  local chosen=${1:A} copy bdir
  local PROBED_VALID=0 PROBED_PRESENT=0 PROBED_INVALID=0 PROBED_BYTES=0 PROBED_MTIME=0 PROBED_MISSING="" PROBED_INVALID_LIST=""
  local -a PROBED_PATHS=()
  VERDICT=ok MESSAGE="baseq3 pak0.pk3..pak8.pk3 found." BASEQ3_DIR="" FOLDER_PAKS=0 FOLDER_BYTES=0 FOLDER_TA=0
  bdir=$(find_baseq3_dir "$chosen")
  if [[ -z "$bdir" ]]; then
    VERDICT=missing MESSAGE="No baseq3/pak0.pk3..pak8.pk3 in that folder."
    return 0
  fi
  for copy in "$Q3N_IMPORTED" "$Q3N_STEAM_COPY" "$Q3N_DEPOT_COPY"; do
    if [[ "$bdir" == "${copy:A}/baseq3" || "$bdir" == "${copy:A}.new/baseq3" ]]; then
      VERDICT=missing MESSAGE="That folder is the copy already made."
      return 0
    fi
  done
  if depot_has_temp_files "$(origin_dir_from_baseq3 "$bdir")" || dir_has_temp_files "$bdir"; then
    VERDICT=missing MESSAGE="That folder has partial download temp files (.part/.tmp/.download/.downloading)."
    return 0
  fi
  probe_paks "$bdir" 8 || true
  FOLDER_PAKS=$PROBED_VALID
  FOLDER_BYTES=$PROBED_BYTES
  if (( PROBED_VALID < 9 )); then
    VERDICT=missing MESSAGE="Incomplete or invalid baseq3 paks ($PROBED_VALID/9 valid; missing/invalid: $PROBED_MISSING)."
    return 0
  fi
  BASEQ3_DIR="$bdir"
  local origin=$(origin_dir_from_baseq3 "$bdir")
  local TA_IS TA_PAKS TA_BYTES TA_MTIME TA_HAS_TEMP TA_MISSING TA_RESOLVED
  probe_ta_dir "$origin" 0 || true
  if [[ "$TA_IS" == found ]]; then
    FOLDER_TA=1
    MESSAGE="baseq3 pak0.pk3..pak8.pk3 and Team Arena missionpack found."
  fi
  return 0
}

check_folder() {
  [[ -n "${1:-}" ]] || die "usage: q3-native.zsh check folder <dir>"
  folder_verdict "$1"
  print -r -- "folder=${1:A}"
  print -r -- "folder_state=$VERDICT"
  print -r -- "folder_message=$MESSAGE"
  print -r -- "folder_paks=$FOLDER_PAKS"
  print -r -- "folder_missionpack=$FOLDER_TA"
}

copy_q3_data() {
  local chosen=${1:A} to=$2 key=$3 ta_extra=${4:-} free i
  local -i total=0 ta_bytes=0 ta_count=0
  local PROBED_VALID=0 PROBED_PRESENT=0 PROBED_INVALID=0 PROBED_BYTES=0 PROBED_MTIME=0 PROBED_MISSING="" PROBED_INVALID_LIST=""
  local -a PROBED_PATHS=() base_paths=() ta_paths=()
  local ta_copied=0 ta_src=""
  conf_set $key ""
  folder_verdict "$chosen"
  if [[ "$VERDICT" != ok ]]; then
    conf_set $key "$MESSAGE"
    say "$chosen: $MESSAGE" >&2
    return 1
  fi
  COPIED_ORIGIN=$(origin_dir_from_baseq3 "$BASEQ3_DIR")
  probe_paks "$BASEQ3_DIR" 8 || true
  base_paths=("${PROBED_PATHS[@]}")
  total=$PROBED_BYTES

  local TA_IS TA_PAKS TA_BYTES TA_MTIME TA_HAS_TEMP TA_MISSING TA_RESOLVED
  if probe_ta_dir "$COPIED_ORIGIN" 0 && [[ "$TA_IS" == found ]]; then
    ta_src="$TA_RESOLVED"
  elif [[ "$TA_IS" == downloading ]]; then
    say "warning: ignoring incomplete missionpack in $COPIED_ORIGIN ($TA_MISSING)"
  fi
  if [[ -z "$ta_src" && -n "$ta_extra" && -d "$ta_extra" ]]; then
    if probe_ta_dir "$ta_extra" 1 && [[ "$TA_IS" == found ]]; then
      ta_src="$TA_RESOLVED"
    elif [[ "$TA_IS" == downloading ]]; then
      say "warning: ignoring incomplete Team Arena depot in $ta_extra"
    fi
  fi
  if [[ -n "$ta_src" ]]; then
    probe_paks "$ta_src" 3 || true
    if (( PROBED_INVALID == 0 )) && [[ -n "${PROBED_PATHS[1]:-}" ]]; then
      ta_paths=("${PROBED_PATHS[@]}")
      ta_count=$PROBED_VALID
      ta_bytes=$PROBED_BYTES
      total=$((total + ta_bytes))
    fi
  fi

  conf_set import_total "$total"
  mkdir -p "$Q3N_STORE"
  free=$(df -Pk "$Q3N_STORE" | awk 'NR == 2 { print $4 }')
  if (( free * 1024 < total )) && [[ "$(df -P "$Q3N_STORE" | awk 'NR == 2 { print $1 }')" != "$(df -P "$BASEQ3_DIR" | awk 'NR == 2 { print $1 }')" ]]; then
    conf_set $key "Not enough room: $(((total + 500000) / 1000000)) MB are needed."
    say "not enough room in $Q3N_STORE for $(((total + 500000) / 1000000)) MB" >&2
    return 1
  fi

  say "cloning/copying baseq3/pak0.pk3..pak8.pk3 from $BASEQ3_DIR"
  rm -rf "$to.new"
  mkdir -p "$to.new/baseq3"
  for (( i = 0; i <= 8; i++ )); do
    if ! copy_in "$base_paths[$((i + 1))]" "$to.new/baseq3/pak${i}.pk3"; then
      rm -rf "$to.new"
      conf_set $key "pak${i}.pk3 could not be copied."
      say "$base_paths[$((i + 1))] does not copy" >&2
      return 1
    fi
  done

  if (( ta_count > 0 )); then
    if (( ta_count == 1 )); then
      say "cloning/copying Team Arena missionpack/pak0.pk3 from $ta_src"
    else
      say "cloning/copying Team Arena missionpack (${ta_count} paks) from $ta_src"
    fi
    mkdir -p "$to.new/missionpack"
    for (( i = 0; i <= 3; i++ )); do
      [[ -n "${ta_paths[$((i + 1))]:-}" ]] || continue
      if ! copy_in "$ta_paths[$((i + 1))]" "$to.new/missionpack/pak${i}.pk3"; then
        rm -rf "$to.new"
        conf_set $key "missionpack/pak${i}.pk3 could not be copied."
        say "$ta_paths[$((i + 1))] does not copy" >&2
        return 1
      fi
    done
    ta_copied=1
  fi

  rm -rf "$to"
  mv "$to.new" "$to"
  if ! has_data "$to" || { (( ta_copied )) && { ! has_missionpack "$to" || [[ "$(count_valid_paks "$to" missionpack 3)" != "$ta_count" ]]; }; }; then
    conf_set $key "The copy did not finish."
    say "the copy in $to is incomplete" >&2
    return 1
  fi
  if (( ta_copied )); then
    if (( ta_count == 1 )); then
      say "baseq3 (pak0..pak8) and missionpack (pak0) are in $to"
    else
      say "baseq3 (pak0..pak8) and missionpack (${ta_count} paks) are in $to"
    fi
  else
    say "baseq3 (pak0..pak8) is in $to/baseq3"
  fi
}

import_folder() {
  local dir=$1 ta_extra=${2:-}
  conf_set folder_tried "${dir:A}"
  copy_q3_data "$dir" "$Q3N_IMPORTED" folder_error "$ta_extra" || return 1
  conf_set folder "${dir:A}"
  conf_set folder_tried ""
}

import_missionpack() {
  local explicit=${1:-} target="" src="" i
  local TA_IS TA_PAKS TA_BYTES TA_MTIME TA_HAS_TEMP TA_MISSING TA_RESOLVED
  local PROBED_VALID=0 PROBED_PRESENT=0 PROBED_INVALID=0 PROBED_BYTES=0 PROBED_MTIME=0 PROBED_MISSING="" PROBED_INVALID_LIST=""
  local -a PROBED_PATHS=()
  target=$(data_dir)
  [[ -n "$target" ]] || die "import base Quake III Arena first before importing Team Arena"
  q3_running && die "Quake III Arena is running: stop it before importing Team Arena"
  if [[ -n "$explicit" ]]; then
    [[ -d "$explicit" || -f "$explicit" ]] || die "Team Arena source does not exist: $explicit"
    probe_ta_dir "$explicit" 1 || true
    [[ "$TA_IS" == found ]] || die "Team Arena source in $explicit is incomplete or invalid (state=$TA_IS; missing/invalid: ${TA_MISSING:-pak0.pk3})"
    src="$TA_RESOLVED"
  else
    ta_depot_state
    if [[ "$TA_DEPOT_IS" == found ]]; then
      probe_ta_dir "$TA_DEPOT_DIR" 1 || true
      src="$TA_RESOLVED"
    else
      steam_state
      ta_steam_state
      if [[ "$TA_STEAM_IS" == found ]]; then
        probe_ta_dir "$TA_STEAM_DIR" 1 || true
        src="$TA_RESOLVED"
      else
        die "no complete Team Arena source found (ta_depot=$TA_DEPOT_IS in $TA_DEPOT_DIR, ta_steam=$TA_STEAM_IS): run download_depot 2350 2351 or pass a folder"
      fi
    fi
  fi
  ! dir_has_temp_files "$src" || die "Team Arena source in $src has partial download temp files"
  probe_paks "$src" 3 || true
  (( PROBED_INVALID == 0 )) && [[ -n "${PROBED_PATHS[1]:-}" ]] || die "incomplete or invalid Team Arena paks in $src (${TA_MISSING:-pak0.pk3})"
  rm -rf "$target/missionpack.new"
  mkdir -p "$target/missionpack.new"
  for (( i = 0; i <= 3; i++ )); do
    [[ -n "${PROBED_PATHS[$((i + 1))]:-}" ]] || continue
    copy_in "$PROBED_PATHS[$((i + 1))]" "$target/missionpack.new/pak${i}.pk3" || {
      rm -rf "$target/missionpack.new"
      die "missionpack/pak${i}.pk3 could not be copied from $src"
    }
  done
  rm -rf "$target/missionpack"
  mv "$target/missionpack.new" "$target/missionpack"
  has_missionpack "$target" && [[ "$(count_valid_paks "$target" missionpack 3)" == "$PROBED_VALID" ]] || die "missionpack copy verification failed in $target/missionpack"
  conf_set ta_source_path "${src:A}"
  if (( PROBED_VALID == 1 )); then
    say "Team Arena missionpack/pak0.pk3 imported into $target/missionpack from $src"
  else
    say "Team Arena missionpack (${PROBED_VALID} paks) imported into $target/missionpack from $src"
  fi
}

use_source() {
  local what=${1:-} busy=$(busy_now) step="" dir=""
  local origin_path="" origin_label="" ta_extra=""
  COPIED_ORIGIN=""
  [[ -z "$busy" ]] || die "$busy is still running: wait for it (scripts/q3-native.zsh source), then try again"
  shift 2>/dev/null || true
  case "$what" in
    depot)
      (( $# == 0 )) || die "usage: q3-native.zsh use depot | use steam | use folder <dir> | use none"
      depot_state
      ta_depot_state
      [[ "$TA_DEPOT_IS" != found ]] || ta_extra="$TA_DEPOT_DIR"
      if [[ "$DEPOT_IS" == found ]]; then
        if ! { has_data "$Q3N_DEPOT_COPY" && q3_running; }; then step=use-depot; fi
      elif has_data "$Q3N_DEPOT_COPY"; then
        step=""
      else
        die "native Steam depot 2201 is not ready (depot=$DEPOT_IS in $DEPOT_DIR): run download_depot 2200 2201 in macOS Steam console"
      fi ;;
    steam)
      (( $# == 0 )) || die "usage: q3-native.zsh use steam"
      steam_state
      ta_depot_state
      ta_steam_state
      if [[ "$TA_STEAM_IS" == found ]]; then ta_extra="$TA_STEAM_DIR"
      elif [[ "$TA_DEPOT_IS" == found ]]; then ta_extra="$TA_DEPOT_DIR"
      fi
      [[ "$STEAM_IS" == found ]] || die "no complete Steam Quake 3 Arena install found (steam=$STEAM_IS in $STEAM_FOUND_DIR): use depot or use folder <dir>"
      if (( STEAM_IN_LIVE )) && ! { has_data "$Q3N_STEAM_COPY" && q3_running; }; then step=use-steam; fi ;;
    folder)
      dir=${1:-}
      [[ -n "$dir" ]] || die "usage: q3-native.zsh use folder <dir>"
      shift
      (( $# == 0 )) || die "usage: q3-native.zsh use folder <dir>"
      [[ "$(conf_get source)" != folder ]] || ! q3_running || die "Quake III Arena runs on the copy that would be replaced: stop it first"
      step=use-folder ;;
    none)
      conf_set source ""; conf_set source_path ""; conf_set source_label ""
      conf_set folder_error ""; conf_set folder_tried ""; conf_set depot_error ""; conf_set steam_error ""
      rm -f "$Q3N_CURRENT"
      say "no source is chosen (the copied data stays on disk)"
      return 0 ;;
    *)
      die "usage: q3-native.zsh use depot | use steam | use folder <dir> | use none" ;;
  esac

  mkdir -p "$Q3N_STORE"
  if [[ -n "$step" ]]; then
    print -r -- "$step $$" >"$Q3N_BUSY"
    case "$what" in
      depot)  copy_q3_data "$DEPOT_DIR" "$Q3N_DEPOT_COPY" depot_error "$ta_extra" ;;
      steam)  copy_q3_data "$STEAM_FOUND_DIR" "$Q3N_STEAM_COPY" steam_error "$ta_extra" ;;
      folder) import_folder "$dir" "$ta_extra" ;;
    esac || { rm -f "$Q3N_BUSY"; return 1; }
    rm -f "$Q3N_BUSY"
  fi

  case "$what" in
    depot)
      if [[ -n "$step" ]]; then
        origin_path="${DEPOT_DIR:A}"
        conf_set depot_source_path "$origin_path"
      else
        origin_path=$(conf_get depot_source_path)
        [[ -n "$origin_path" ]] || origin_path="${DEPOT_DIR:+${DEPOT_DIR:A}}"
        [[ -n "$origin_path" ]] || origin_path="$Q3N_DEPOT_COPY"
      fi
      origin_label="Steam (macOS)" ;;
    steam)
      if (( STEAM_IN_LIVE )); then
        origin_path="${STEAM_FOUND_DIR:A}"
        origin_label=$(source_label_for_path "$origin_path" "Steam (macOS)")
        conf_set steam_source_path "$origin_path"
        conf_set steam_source_label "$origin_label"
      else
        origin_path=$(conf_get steam_source_path)
        origin_label=$(conf_get steam_source_label)
        [[ -n "$origin_path" ]] || origin_path="$Q3N_STEAM_COPY"
        [[ -n "$origin_label" ]] || origin_label="Steam (macOS)"
      fi ;;
    folder)
      origin_path="${COPIED_ORIGIN:-${dir:A}}"
      origin_label=$(source_label_for_path "$origin_path" "Existing Quake III Arena folder") ;;
  esac

  [[ "$what" == folder ]] || { conf_set folder_error ""; conf_set folder_tried ""; }
  conf_set source "$what"
  conf_set source_path "$origin_path"
  conf_set source_label "$origin_label"
  point_current "$(source_dir "$what")"
  say "Quake III Native uses $what ($(source_dir "$what")/baseq3)"
}

cmd_import() {
  local sub=${1:-} chosen
  case "$sub" in
    "")
      chosen=$(conf_get source)
      if [[ "$chosen" == (depot|steam) ]]; then
        use_source "$chosen"
      elif [[ "$chosen" == folder ]]; then
        local f=$(conf_get folder)
        [[ -n "$f" ]] || die "no folder recorded for source=folder: pass q3-native.zsh import folder <dir>"
        use_source folder "$f"
      else
        depot_state
        if [[ "$DEPOT_IS" == found ]]; then
          use_source depot
        else
          steam_state
          if [[ "$STEAM_IS" == found ]]; then
            use_source steam
          else
            die "no ready Quake III Arena source found: run scripts/q3-native.zsh source or pass import folder <dir>"
          fi
        fi
      fi ;;
    depot|steam)
      shift
      (( $# == 0 )) || die "usage: q3-native.zsh import [depot | steam | folder <dir> | missionpack [dir] | <dir>]"
      use_source "$sub" ;;
    folder)
      shift
      use_source folder "$@" ;;
    missionpack|--missionpack)
      shift
      (( $# <= 1 )) || die "usage: q3-native.zsh import missionpack [dir]"
      import_missionpack "${1:-}" ;;
    *)
      (( $# == 1 )) || die "usage: q3-native.zsh import [depot | steam | folder <dir> | missionpack [dir] | <dir>]"
      use_source folder "$sub" ;;
  esac
}

discover_config_in_root() {
  local root=$1 label=$2 skip=$3 cand resolved mtime
  local -a cfg=()
  [[ -n "$root" && -d "$root" ]] || return 0
  for cand in "$root"/(#i)baseq3(N/); do
    resolved=${cand:A}
    [[ "$resolved" != "$skip" ]] || continue
    [[ -z "${_CFG_SEEN[$resolved]:-}" ]] || continue
    _CFG_SEEN[$resolved]=1
    cfg=("$resolved"/(#i)q3config.cfg(N.[1]) "$resolved"/(#i)autoexec.cfg(N.[1]))
    (( $#cfg )) || continue
    mtime=$(file_mtime "$cfg[1]")
    if (( ${mtime:-0} > _CFG_BEST_MTIME )); then
      _CFG_BEST_MTIME=${mtime:-0}
      DETECTED_CONFIG_DIR="$resolved"
      DETECTED_CONFIG_LABEL="$label"
    fi
  done
}

discover_config() {
  DETECTED_CONFIG_DIR=""
  DETECTED_CONFIG_LABEL=""
  DETECTED_CONFIG_COUNT=0
  local skip="${Q3N_HOME:A}/baseq3"
  local -A _CFG_SEEN=()
  local -i _CFG_BEST_MTIME=-1
  local src_path=$(conf_get source_path) src_label=$(conf_get source_label) d
  local -a cfgs=()

  if [[ -n "$src_path" && -d "$src_path" ]]; then
    discover_config_in_root "$src_path" "${src_label:-Existing Quake III Arena folder}" "$skip"
  fi
  d=$(data_dir)
  if [[ -n "$d" && -d "$d" ]] && [[ -z "$src_path" || "${d:A}" != "${src_path:A}" ]]; then
    discover_config_in_root "$d" "${src_label:-Existing Quake III Arena folder}" "$skip"
  fi
  if [[ -n "${STEAM_FOUND_DIR:-}" && -d "$STEAM_FOUND_DIR" ]]; then
    discover_config_in_root "$STEAM_FOUND_DIR" "Steam (macOS)" "$skip"
  fi
  if [[ -n "$DETECTED_CONFIG_DIR" ]]; then
    cfgs=("$DETECTED_CONFIG_DIR"/*.(#i)cfg(N.))
    DETECTED_CONFIG_COUNT=$#cfgs
  fi
}

resolve_config_dir() {
  local raw=${1:-} resolved cand
  local -a cfgs=()
  [[ -n "$raw" && -d "$raw" ]] || die "config directory does not exist: ${raw:-<empty>}"
  resolved=${raw:A}
  cfgs=("$resolved"/*.(#i)cfg(N.))
  if (( $#cfgs > 0 )); then
    print -r -- "$resolved"
    return 0
  fi
  for cand in "$resolved"/(#i)baseq3(N/); do
    cfgs=("$cand"/*.(#i)cfg(N.))
    if (( $#cfgs > 0 )); then
      print -r -- "${cand:A}"
      return 0
    fi
  done
  die "no .cfg files found in $resolved"
}

sanitize_q3_cfg() {
  local cfg=$1 rc=0
  [[ -f "$cfg" && -r "$cfg" ]] || return 1
  grep -qE '^[[:space:]]*seta?[[:space:]]+(cl_renderer|r_lastValidRenderer|r_glDriver|r_gl_renderer|r_gl_vendor)[[:space:]]' "$cfg" || return 0
  grep -Ev '^[[:space:]]*seta?[[:space:]]+(cl_renderer|r_lastValidRenderer|r_glDriver|r_gl_renderer|r_gl_vendor)[[:space:]]' "$cfg" >"$cfg.tmp" || rc=$?
  if (( rc > 1 )); then
    rm -f "$cfg.tmp"
    return 1
  fi
  mv -f "$cfg.tmp" "$cfg"
}

import_config() {
  local src_dir="" dst="$Q3N_HOME/baseq3" f
  local -a cfgs=()
  q3_running && die "Quake III Arena is running and would overwrite q3config.cfg on exit: stop it first"
  if [[ -n "${1:-}" ]]; then
    src_dir=$(resolve_config_dir "$1")
  else
    steam_state
    discover_config
    [[ -n "$DETECTED_CONFIG_DIR" ]] || die "no Quake III Arena config found to import (pass a directory to import-config <dir>)"
    src_dir="$DETECTED_CONFIG_DIR"
  fi
  [[ "${src_dir:A}" != "${dst:A}" ]] || die "config source is already $dst"
  cfgs=("$src_dir"/*.(#i)cfg(N.))
  (( $#cfgs > 0 )) || die "no .cfg files found in $src_dir"
  mkdir -p "$dst"
  for f in "${cfgs[@]}"; do
    [[ ! -f "$dst/${f:t}" ]] || cp -f "$dst/${f:t}" "$dst/${f:t}.bak" || die "could not back up existing ${f:t} in $dst"
    cp -f "$f" "$dst/${f:t}" || die "could not copy ${f:t} from $src_dir"
  done
  [[ ! -f "$dst/q3config.cfg" ]] || sanitize_q3_cfg "$dst/q3config.cfg" || die "could not sanitize $dst/q3config.cfg"
  kv_set "$Q3N_CONFIG_CONF" config_source "$src_dir"
  say "imported $#cfgs config file(s) from $src_dir"
}

cmd_apply_defaults() {
  q3_running && die "Quake III Arena is running. Close the game before changing its config."
  local busy=$(busy_now)
  [[ -z "$busy" ]] || die "Another operation is still running. Wait for it to finish first."
  local dst="$Q3N_HOME/baseq3" cfg="$Q3N_HOME/baseq3/q3config.cfg"
  local tmp_defaults="$dst/.pro-defaults.$$" tmp_out="$cfg.tmp.$$"
  mkdir -p "$dst"
  cat >"$tmp_defaults" <<'DEFAULTS'
cg_trueLightning 1
cg_enemyModel tankjr/pm
cg_enemyColors iiiii
cg_forceColors 1
cg_teamRails 2
rate 25000
snaps 40
cl_maxpackets 125
cg_predictItems 0
cg_smoothClients 0
cg_bobup 0
cg_bobpitch 0
cg_bobroll 0
cg_runpitch 0
cg_runroll 0
cg_drawTimer 1
cg_crosshairHealth 0
cg_crosshairSize 20
r_picmip 0
r_vertexLight 0
r_fastsky 0
r_overBrightBits 1
r_ext_multisample 4
r_textureMode GL_LINEAR_MIPMAP_LINEAR
r_ext_max_anisotropy 16
r_fovAspectAdjust 1
cg_fov 110
DEFAULTS
  if [[ -f "$cfg" ]]; then
    if [[ ! -e "$cfg.bak" ]]; then
      cp -f "$cfg" "$cfg.bak" || { rm -f "$tmp_defaults"; die "Could not back up the existing config."; }
    fi
    awk '
      NR == FNR {
        k = tolower($1)
        ord[++n] = k
        canon[k] = $1
        val[k] = $2
        next
      }
      {
        line = $0
        sub(/\r$/, "", line)
        nf = split(line, tok)
        if (nf >= 3 && (tolower(tok[1]) == "seta" || tolower(tok[1]) == "set") && tok[2] ~ /^[A-Za-z0-9_]+$/) {
          cname = tolower(tok[2])
          if (cname in val) {
            if (!(cname in seen)) {
              print "seta " canon[cname] " \"" val[cname] "\""
              seen[cname] = 1
            }
            next
          }
        }
        print line
      }
      END {
        for (i = 1; i <= n; i++) {
          k = ord[i]
          if (!(k in seen)) {
            print "seta " canon[k] " \"" val[k] "\""
          }
        }
      }
    ' "$tmp_defaults" "$cfg" >"$tmp_out" || { rm -f "$tmp_defaults" "$tmp_out"; die "Could not apply Starter Config."; }
  else
    awk '{ print "seta " $1 " \"" $2 "\"" }' "$tmp_defaults" >"$tmp_out" || { rm -f "$tmp_defaults" "$tmp_out"; die "Could not save the updated config."; }
  fi
  rm -f "$tmp_defaults"
  mv -f "$tmp_out" "$cfg" || { rm -f "$tmp_out"; die "Could not save the updated config."; }
  kv_set "$Q3N_CONFIG_CONF" pro_defaults 1
  say "applied Starter Config to $cfg"
}

cmd_sync_config() {
  q3_running && die "Quake III Arena is running. Close the game before changing its config."
  local busy=$(busy_now)
  [[ -z "$busy" ]] || die "Another operation is still running. Wait for it to finish first."
  local src_cfg="$Q3N_HOME/baseq3/q3config.cfg"
  [[ -f "$src_cfg" ]] || die "No player config exists yet. Launch the game or apply Starter Config first."

  local d=$(data_dir)
  local -a MODS_IDS=() targets=() synced=()
  local MODS_TA_OK=0 MODS_COUNT=0 MODS_IDS_CSV="" MODS_LIST_PIPE=""
  local m dst_dir dst_cfg tmp_dst
  discover_mods "$d"
  for m in "${MODS_IDS[@]}"; do
    [[ "${(L)m}" != baseq3 ]] || continue
    targets+=("$m")
  done
  (( $#targets > 0 )) || die "No installed mods found to sync."

  mkdir -p "$Q3N_HOME"
  local tmp_allow="$Q3N_HOME/.sync-allow.$$"
  local tmp_extract="$Q3N_HOME/.sync-extract.$$"
  cat >"$tmp_allow" <<'ALLOW'
name
model
headmodel
team_model
team_headmodel
color1
color2
handicap
sex
cg_forceModel
cg_enemyModel
cg_enemyColors
cg_forceColors
cg_teamRails
cg_teamModel
cg_teamColors
cg_deferPlayers
sensitivity
cl_mouseAccel
cl_mouseAccelOffset
cl_mouseAccelStyle
m_pitch
m_yaw
m_forward
m_side
m_filter
in_mouse
in_nograb
cl_run
cl_freelook
cg_autoswitch
s_volume
s_musicvolume
s_khz
s_mixahead
s_mixPreStep
s_doppler
s_muteWhenMinimized
s_muteWhenUnfocused
s_sdlDevSamps
cg_noTaunt
cg_noVoiceChats
cg_noVoiceText
cg_fov
cg_zoomfov
cg_trueLightning
cg_drawGun
cg_drawCrosshair
cg_crosshairSize
cg_crosshairHealth
cg_crosshairX
cg_crosshairY
cg_drawTimer
cg_drawFPS
cg_drawStatus
cg_draw2D
cg_draw3dIcons
cg_drawIcons
cg_drawAmmoWarning
cg_drawAttacker
cg_drawRewards
cg_drawTeamOverlay
cg_lagometer
cg_simpleItems
cg_gibs
cg_brassTime
cg_marks
cg_shadows
cg_railTrailTime
cg_oldRail
cg_oldRocket
cg_oldPlasma
cg_bobup
cg_bobpitch
cg_bobroll
cg_runpitch
cg_runroll
cg_predictItems
cg_smoothClients
cg_scorePlums
cg_noProjectileTrail
r_fullscreen
r_mode
r_modeFullscreen
r_customWidth
r_customHeight
r_noborder
r_gamma
r_intensity
r_overBrightBits
r_mapOverBrightBits
r_picmip
r_detailtextures
r_lodbias
r_lodCurveError
r_subdivisions
r_vertexLight
r_dynamiclight
r_fastsky
r_drawSun
r_flares
r_bloom
r_hdr
r_ext_multisample
r_ext_supersample
r_ext_texture_filter_anisotropic
r_ext_max_anisotropy
r_textureMode
r_swapInterval
r_fovAspectAdjust
r_renderScale
r_renderWidth
r_renderHeight
r_dlightMode
r_greyscale
rate
snaps
cl_maxpackets
cl_packetdup
cl_timeNudge
cl_allowDownload
cl_anonymous
com_maxfpsUnfocused
ALLOW
  awk '
    NR == FNR {
      allow[tolower($1)] = 1
      next
    }
    {
      line = $0
      sub(/\r$/, "", line)
      nf = split(line, tok)
      if (nf < 3) {
        next
      }
      cmd = tolower(tok[1])
      if (cmd == "bind") {
        k = tok[2]
        gsub(/^"|"$/, "", k)
        k = tolower(k)
        if (k != "") {
          if (!(k in bind_seen)) {
            bind_seen[k] = 1
            bind_ord[++nb] = k
          }
          bind_line[k] = line
        }
      } else if ((cmd == "seta" || cmd == "set") && tok[2] ~ /^[A-Za-z0-9_]+$/) {
        k = tolower(tok[2])
        if (k in allow) {
          if (!(k in cvar_seen)) {
            cvar_seen[k] = 1
            cvar_ord[++nc] = k
          }
          cvar_line[k] = line
        }
      }
    }
    END {
      for (i = 1; i <= nb; i++) {
        k = bind_ord[i]
        print "B\t" k "\t" bind_line[k]
      }
      for (i = 1; i <= nc; i++) {
        k = cvar_ord[i]
        print "C\t" k "\t" cvar_line[k]
      }
    }
  ' "$tmp_allow" "$src_cfg" >"$tmp_extract" || { rm -f "$tmp_allow" "$tmp_extract"; die "Could not read the player config."; }
  rm -f "$tmp_allow"
  if [[ ! -s "$tmp_extract" ]]; then
    rm -f "$tmp_extract"
    say "nothing to sync: baseq3/q3config.cfg has no binds or syncable settings"
    return 0
  fi

  for m in "${targets[@]}"; do
    dst_dir="$Q3N_HOME/$m"
    dst_cfg="$dst_dir/q3config.cfg"
    tmp_dst="$dst_cfg.tmp.$$"
    mkdir -p "$dst_dir"
    if [[ -f "$dst_cfg" ]]; then
      if [[ ! -e "$dst_cfg.bak" ]]; then
        cp -f "$dst_cfg" "$dst_cfg.bak" || { rm -f "$tmp_extract"; die "Could not back up the existing mod config."; }
      fi
      awk '
        NR == FNR {
          t1 = index($0, "\t")
          rest = substr($0, t1 + 1)
          t2 = index(rest, "\t")
          kind = substr($0, 1, t1 - 1)
          k = substr(rest, 1, t2 - 1)
          val = substr(rest, t2 + 1)
          if (kind == "B") {
            b_ord[++nb] = k
            b_val[k] = val
          } else if (kind == "C") {
            c_ord[++nc] = k
            c_val[k] = val
          }
          next
        }
        {
          line = $0
          sub(/\r$/, "", line)
          nf = split(line, tok)
          if (nf >= 3) {
            cmd = tolower(tok[1])
            if (cmd == "bind") {
              k = tok[2]
              gsub(/^"|"$/, "", k)
              k = tolower(k)
              if (k in b_val) {
                if (!(k in b_done)) {
                  print b_val[k]
                  b_done[k] = 1
                }
                next
              }
            } else if ((cmd == "seta" || cmd == "set") && tok[2] ~ /^[A-Za-z0-9_]+$/) {
              k = tolower(tok[2])
              if (k in c_val) {
                if (!(k in c_done)) {
                  print c_val[k]
                  c_done[k] = 1
                }
                next
              }
            }
          }
          print line
        }
        END {
          for (i = 1; i <= nb; i++) {
            k = b_ord[i]
            if (!(k in b_done)) {
              print b_val[k]
            }
          }
          for (i = 1; i <= nc; i++) {
            k = c_ord[i]
            if (!(k in c_done)) {
              print c_val[k]
            }
          }
        }
      ' "$tmp_extract" "$dst_cfg" >"$tmp_dst" || { rm -f "$tmp_extract" "$tmp_dst"; die "Could not update mod config."; }
    else
      awk '
        {
          t1 = index($0, "\t")
          rest = substr($0, t1 + 1)
          t2 = index(rest, "\t")
          print substr(rest, t2 + 1)
        }
      ' "$tmp_extract" >"$tmp_dst" || { rm -f "$tmp_extract" "$tmp_dst"; die "Could not save mod config."; }
      if [[ "${(L)m}" == cpma && -f "$Q3N_HOME/cpma/hud/q3mac4k.cfg" ]]; then
        print -r -- 'seta ch_file "q3mac4k"' >>"$tmp_dst"
      fi
    fi
    mv -f "$tmp_dst" "$dst_cfg" || { rm -f "$tmp_extract" "$tmp_dst"; die "Could not save mod config."; }
    synced+=("$m")
  done
  rm -f "$tmp_extract"
  say "synced config to $#synced mod(s): ${(j:, :)synced}"
}

mod_dir_has_valid_pk3() {
  local d=$1 f
  [[ -d "$d" ]] || return 1
  for f in "$d"/*.(#i)pk3(N.); do
    zip_complete "$f" && return 0
  done
  return 1
}

discover_mods() {
  local base_dir=${1:-} root sub name lower
  local -A seen=()
  local -a extra=() entries=()
  MODS_IDS=(baseq3)
  seen[baseq3]=1
  local ta_ok=0
  if { [[ -n "$base_dir" ]] && has_missionpack "$base_dir"; } || has_missionpack "$Q3N_HOME"; then
    ta_ok=1
    MODS_IDS+=(missionpack)
    seen[missionpack]=1
  fi
  for root in "$base_dir" "$Q3N_HOME"; do
    [[ -n "$root" && -d "$root" ]] || continue
    for sub in "$root"/*(N/); do
      name=${sub:t}
      lower=${(L)name}
      [[ "$lower" != baseq3 && "$lower" != missionpack ]] || continue
      mod_id_valid "$name" || continue
      [[ -z "${seen[$lower]:-}" ]] || continue
      if mod_dir_has_valid_pk3 "$sub"; then
        seen[$lower]=1
        extra+=("$name")
      fi
    done
  done
  if (( $#extra > 0 )); then
    local LC_ALL=C
    extra=("${(@o)extra}")
    MODS_IDS+=("${extra[@]}")
  fi
  for name in "${MODS_IDS[@]}"; do
    entries+=("${name}:$(mod_display_name "$name")")
  done
  MODS_TA_OK=$ta_ok
  MODS_COUNT=$#MODS_IDS
  MODS_IDS_CSV="${(j:,:)MODS_IDS}"
  MODS_LIST_PIPE="${(j:|:)entries}"
}

cmd_mods() {
  local d=$(data_dir) sel=$(pref_get mod)
  local -a MODS_IDS=()
  local MODS_TA_OK=0 MODS_COUNT=0 MODS_IDS_CSV="" MODS_LIST_PIPE=""
  discover_mods "$d"
  print -r -- "mods_dir=$Q3N_HOME"
  print -r -- "mod_selected=$sel"
  print -r -- "mod_selected_name=$(mod_display_name "$sel")"
  print -r -- "missionpack_ready=$MODS_TA_OK"
  print -r -- "mods_count=$MODS_COUNT"
  print -r -- "mods_ids=$MODS_IDS_CSV"
  print -r -- "mods_list=$MODS_LIST_PIPE"
  emit_mod_catalog_status "$d"
}

cmd_mods_dir() {
  print -r -- "$Q3N_HOME"
}

cmd_open_mods() {
  mkdir -p "$Q3N_HOME"
  if [[ -n "${Q3N_OPEN:-}" ]]; then
    "$Q3N_OPEN" "$Q3N_HOME"
  elif [[ "$UNAME_S" == Darwin ]]; then
    open "$Q3N_HOME"
  fi
  print -r -- "$Q3N_HOME"
}

mod_catalog_meta() {
  MOD_CAT_ID=""
  MOD_CAT_NAME=""
  MOD_CAT_SIZE=""
  MOD_CAT_URL=""
  MOD_CAT_TARGET=""
  MOD_CAT_LAYOUT=""
  case "${1:-}" in
    cpma)
      MOD_CAT_ID="cpma"
      MOD_CAT_NAME="CPMA 1.53"
      MOD_CAT_SIZE="16.9 MB"
      MOD_CAT_URL="https://cdn.playmorepromode.com/files/cpma/cpma-1.53-nomaps.zip"
      MOD_CAT_TARGET="cpma"
      MOD_CAT_LAYOUT="prefix" ;;
    cpma-mappack)
      MOD_CAT_ID="cpma-mappack"
      MOD_CAT_NAME="CPMA Mappack"
      MOD_CAT_SIZE="122.5 MB"
      MOD_CAT_URL="https://cdn.playmorepromode.com/files/cpma-mappack-full.zip"
      MOD_CAT_TARGET="cpma"
      MOD_CAT_LAYOUT="flat" ;;
    osp)
      MOD_CAT_ID="osp"
      MOD_CAT_NAME="OSP 1.03a"
      MOD_CAT_SIZE="55.9 MB"
      MOD_CAT_URL="https://osp.dget.cc/orangesmoothie/downloads/osp-Quake3-1.03a_full.zip"
      MOD_CAT_TARGET="osp"
      MOD_CAT_LAYOUT="prefix" ;;
    defrag)
      MOD_CAT_ID="defrag"
      MOD_CAT_NAME="DeFRaG 1.91.27"
      MOD_CAT_SIZE="4.0 MB"
      MOD_CAT_URL="https://q3defrag.org/files/defrag/defrag_1.91.27.zip"
      MOD_CAT_TARGET="defrag"
      MOD_CAT_LAYOUT="prefix" ;;
    *)
      return 1 ;;
  esac
}

mod_catalog_dir_has_non_map_pk3() {
  local d=$1 f
  [[ -d "$d" ]] || return 1
  for f in "$d"/*.(#i)pk3(N.); do
    [[ "${(L)f:t}" != map_*.pk3 ]] || continue
    zip_complete "$f" && return 0
  done
  return 1
}

mod_catalog_dir_has_map_pk3() {
  local d=$1 f
  [[ -d "$d" ]] || return 1
  for f in "$d"/(#i)map_*.pk3(N.); do
    zip_complete "$f" && return 0
  done
  return 1
}

mod_catalog_is_installed() {
  local id=$1 base_dir=${2:-} root
  case "$id" in
    cpma)
      for root in "$Q3N_HOME" "$base_dir"; do
        [[ -n "$root" ]] && mod_catalog_dir_has_non_map_pk3 "$root/cpma" && return 0
      done
      return 1 ;;
    cpma-mappack)
      for root in "$Q3N_HOME" "$base_dir"; do
        [[ -n "$root" ]] && mod_catalog_dir_has_map_pk3 "$root/cpma" && return 0
      done
      return 1 ;;
    osp|defrag)
      for root in "$Q3N_HOME" "$base_dir"; do
        [[ -n "$root" ]] && mod_dir_has_valid_pk3 "$root/$id" && return 0
      done
      return 1 ;;
    *)
      return 1 ;;
  esac
}

emit_mod_catalog_status() {
  local base_dir=${1:-} id inst
  local MOD_CAT_ID MOD_CAT_NAME MOD_CAT_SIZE MOD_CAT_URL MOD_CAT_TARGET MOD_CAT_LAYOUT
  local -a entries=() installed=() available=()
  for id in cpma cpma-mappack osp defrag; do
    mod_catalog_meta "$id" || continue
    if mod_catalog_is_installed "$id" "$base_dir"; then
      inst=1
      installed+=("$id")
    else
      inst=0
      available+=("$id")
    fi
    entries+=("${MOD_CAT_ID}:${MOD_CAT_NAME}:${MOD_CAT_SIZE}:${inst}")
  done
  print -r -- "mod_catalog=${(j:|:)entries}"
  print -r -- "mod_catalog_installed=${(j:,:)installed}"
  print -r -- "mod_catalog_available=${(j:,:)available}"
}

cmd_mod_catalog() {
  local d=$(data_dir)
  emit_mod_catalog_status "$d"
}

validate_mod_zip() {
  local zip_file=$1 target_mod=$2 layout=$3
  local listing names_out n_list err=""
  zip_complete "$zip_file" || die "downloaded archive is not a valid ZIP file"
  unzip -tq "$zip_file" </dev/null >/dev/null 2>&1 || die "downloaded archive failed ZIP integrity check"
  listing=$(LC_ALL=C unzip -Z -T "$zip_file" </dev/null 2>/dev/null) || die "could not inspect ZIP central directory"
  names_out=$(LC_ALL=C unzip -Z -1 "$zip_file" </dev/null 2>/dev/null) || die "could not list ZIP entries"
  n_list=$(print -r -- "$names_out" | awk 'END { print NR }')

  err=$(print -r -- "$listing" | LC_ALL=C awk -v target="$target_mod" -v layout="$layout" -v nlist="$n_list" '
    function fail(msg) { print msg; failed = 1; exit 1 }
    NR == 2 {
      if (match($0, /number of entries: [0-9]+/)) {
        s = substr($0, RSTART, RLENGTH)
        sub(/^number of entries: /, "", s)
        expected = s + 0
        seen_header = 1
      }
      next
    }
    NR < 3 { next }
    /^[0-9]+ files?, [0-9]+ bytes uncompressed/ { next }
    {
      if (!match($0, /^[A-Za-z?-][^ \t]*[ \t]+[0-9]+\.[0-9]+[ \t]+[A-Za-z0-9_]+[ \t]+[0-9]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[0-9]{8}\.[0-9]{6} /)) {
        fail("unexpected ZIP directory entry format")
      }
      mode = $1
      ftype = substr(mode, 1, 1)
      if (ftype == "l") {
        name = substr($0, RLENGTH + 1)
        fail("symlink entry rejected: " name)
      }
      if (ftype != "-" && ftype != "d" && ftype != "?") {
        name = substr($0, RLENGTH + 1)
        fail("unsupported file type rejected: " name)
      }
      total_bytes += ($4 + 0)
      if (total_bytes > 1073741824) {
        fail("archive uncompressed size exceeds 1 GB safety limit")
      }
      name = substr($0, RLENGTH + 1)
      if (name == "") fail("empty ZIP entry name rejected")
      if (name ~ /[\001-\037\177]/) fail("control character in entry name rejected")
      if (substr(name, 1, 1) == "/") fail("absolute path rejected: " name)
      if (index(name, "\\") > 0) fail("backslash path rejected: " name)
      if (name ~ /^[A-Za-z]:/) fail("drive-prefixed path rejected: " name)

      clean = name
      is_dir = (ftype == "d" || substr(clean, length(clean), 1) == "/")
      if (substr(clean, length(clean), 1) == "/") {
        clean = substr(clean, 1, length(clean) - 1)
      }
      if (clean == "") fail("empty path rejected: " name)

      nseg = split(clean, segs, "/")
      for (i = 1; i <= nseg; i++) {
        if (segs[i] == "" || segs[i] == "." || segs[i] == "..") {
          fail("path traversal rejected: " name)
        }
      }

      top = tolower(segs[1])
      if (top == "baseq3" || top == "missionpack") {
        fail("forbidden write to " top "/ rejected: " name)
      }
      if (layout == "prefix") {
        if (top != target) {
          fail("entry escapes expected mod directory " target "/: " name)
        }
      } else if (layout == "flat") {
        if (is_dir || nseg != 1) {
          fail("entry escapes expected flat mod directory " target "/: " name)
        }
      } else {
        fail("unknown archive layout: " layout)
      }
      count++
    }
    END {
      if (failed) exit 1
      if (!seen_header || expected < 1 || expected > 5000) {
        print "archive entry count out of allowed range (1..5000)"
        exit 1
      }
      if (count != expected || count != (nlist + 0)) {
        print "archive entry count mismatch during validation"
        exit 1
      }
    }' 2>&1) || die "${err:-archive failed security validation}"
}

merge_staged_mod_dir() {
  local stage_mod=$1 dst_mod=$2 rel lower src dst
  [[ ! -L "$Q3N_HOME" ]] || die "refusing to install into symlinked Quake3 home: $Q3N_HOME"
  [[ ! -L "$dst_mod" ]] || die "refusing to install into symlinked mod directory: $dst_mod"
  [[ ! -e "$dst_mod" || -d "$dst_mod" ]] || die "mod target path is not a directory: $dst_mod"
  mkdir -p "$dst_mod"
  chmod 0755 "$dst_mod" 2>/dev/null || true

  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    rel=${rel#./}
    src="$stage_mod/$rel"
    dst="$dst_mod/$rel"
    [[ ! -L "$src" ]] || die "staged entry is a symlink: $rel"
    [[ ! -L "$dst" ]] || die "refusing to overwrite symlink in target mod directory: $rel"
    if [[ -d "$src" ]]; then
      [[ ! -e "$dst" || -d "$dst" ]] || die "target path conflict (expected directory): $rel"
      mkdir -p "$dst"
      chmod 0755 "$dst" 2>/dev/null || true
    elif [[ -f "$src" ]]; then
      [[ ! -d "$dst" ]] || die "target path conflict (expected file): $rel"
      lower=${(L)rel}
      if [[ -e "$dst" && "$lower" == (*.cfg|**/*.cfg) ]]; then
        continue
      fi
      mkdir -p "${dst:h}"
      cp -f "$src" "$dst.q3n.tmp" || die "could not copy $rel into $dst_mod"
      chmod 0644 "$dst.q3n.tmp" || { rm -f "$dst.q3n.tmp"; die "could not set permissions on $rel"; }
      mv -f "$dst.q3n.tmp" "$dst" || { rm -f "$dst.q3n.tmp"; die "could not place $rel into $dst_mod"; }
    else
      die "staged entry is not a regular file or directory: $rel"
    fi
  done < <(cd "$stage_mod" && find . -mindepth 1 | LC_ALL=C sort)
}

write_cpma_4k_superhud() {
  local cpma_dir=$1 hud_dir="$1/hud" hud_file="$1/hud/q3mac4k.cfg"
  [[ ! -L "$cpma_dir" && ! -L "$hud_dir" ]] || die "refusing to write SuperHUD into symlinked path"
  mkdir -p "$hud_dir"
  if [[ ! -e "$hud_file" && ! -L "$hud_file" ]]; then
    cat >"$hud_file.q3n.tmp" <<'HUD'
!DEFAULT
{
  font cpma
  fontsize 6 8
  color 1 1 1 1
  textstyle 1
}

GameTime
{
  rect 290 6 60 16
  fontsize 9 12
  textalign C
  color 1 1 1 0.95
  bgcolor 0 0 0 0.35
  fill
}

FPS
{
  rect 588 6 46 10
  fontsize 6 8
  textalign R
  color 0.85 0.85 0.85 0.8
}

Score_Limit
{
  rect 576 432 58 12
  fontsize 6 8
  textalign C
  color 0.85 0.85 0.85 0.85
}

Score_OWN
{
  rect 576 446 28 16
  fontsize 9 12
  textalign C
  color 1 1 1 1
  bgcolor 0.10 0.35 0.15 0.55
  fill
}

Score_NME
{
  rect 606 446 28 16
  fontsize 9 12
  textalign C
  color 1 1 1 1
  bgcolor 0.45 0.12 0.12 0.55
  fill
}

FlagStatus_OWN
{
  rect 554 446 16 16
}

FlagStatus_NME
{
  rect 554 428 16 16
}

StatusBar_HealthIcon
{
  rect 226 448 14 18
}

StatusBar_HealthCount
{
  rect 242 444 54 24
  fontsize 15 20
  textalign L
  color 1 1 1 1
  textstyle 1
}

StatusBar_AmmoIcon
{
  rect 304 448 14 18
}

StatusBar_AmmoCount
{
  rect 320 444 48 24
  fontsize 15 20
  textalign L
  color 1 0.85 0.25 1
  textstyle 1
}

StatusBar_ArmorIcon
{
  rect 374 448 14 18
}

StatusBar_ArmorCount
{
  rect 390 444 54 24
  fontsize 15 20
  textalign L
  color 0.95 0.65 0.15 1
  textstyle 1
}

WeaponList
{
  rect 6 196 30 12
  fontsize 6 8
  color 1 1 1 0.9
  bgcolor 0 0 0 0.35
  fill
}

Console
{
  rect 6 6 260 44
  fontsize 6 8
  textalign L
  time 4000
}

Chat1
{
  rect 6 410 210 10
  fontsize 6 8
  textalign L
  time 6000
}

Chat2
{
  rect 6 422 210 10
  fontsize 6 8
  textalign L
  time 6000
}

Chat3
{
  rect 6 434 210 10
  fontsize 6 8
  textalign L
  time 6000
}

Chat4
{
  rect 6 446 210 10
  fontsize 6 8
  textalign L
  time 6000
}

ItemPickupIcon
{
  rect 6 392 12 14
  time 3000
}

ItemPickup
{
  rect 20 394 140 10
  fontsize 6 8
  textalign L
  time 3000
}

TargetName
{
  rect 260 264 120 12
  fontsize 6 8
  textalign C
  color 1 1 1 0.9
}

TargetStatus
{
  rect 260 276 120 10
  fontsize 6 8
  textalign C
  color 0.80 0.95 0.80 0.85
}

FragMessage
{
  rect 220 96 200 14
  fontsize 7 10
  textalign C
  time 2500
}

WarmupInfo
{
  rect 220 28 200 12
  fontsize 7 10
  textalign C
}

FollowMessage
{
  rect 220 426 200 12
  fontsize 7 10
  textalign C
}

VoteMessageWorld
{
  rect 6 60 240 12
  fontsize 6 8
  textalign L
}

VoteMessageArena
{
  rect 6 74 240 12
  fontsize 6 8
  textalign L
}

PowerUp1_Icon
{
  rect 604 196 14 18
}

PowerUp1_Time
{
  rect 568 198 32 14
  fontsize 9 12
  textalign R
}

PowerUp2_Icon
{
  rect 604 218 14 18
}

PowerUp2_Time
{
  rect 568 220 32 14
  fontsize 9 12
  textalign R
}
HUD
    chmod 0644 "$hud_file.q3n.tmp"
    mv -f "$hud_file.q3n.tmp" "$hud_file"
  fi
}

cmd_install_mod() {
  setopt localtraps
  local mod_id=${1:-} busy work zip_file stage_work stage_root stage_mod dst_mod
  local MOD_CAT_ID MOD_CAT_NAME MOD_CAT_SIZE MOD_CAT_URL MOD_CAT_TARGET MOD_CAT_LAYOUT
  mod_catalog_meta "$mod_id" || die "unknown mod '$mod_id' (expected cpma, cpma-mappack, osp, or defrag)"
  q3_running && die "Quake III Arena is running: stop it before installing $MOD_CAT_NAME"
  busy=$(busy_now)
  [[ -z "$busy" ]] || die "$busy is still running: wait for it, then try again"
  whence -p unzip >/dev/null || die "unzip is not on the PATH"

  work=$(mktemp -d "${TMPDIR:-/tmp}/q3n-mod.XXXXXX") || die "could not create temporary staging directory"
  trap "chmod -R u+rwX -- ${(q)work} 2>/dev/null || true; rm -rf -- ${(q)work}" EXIT
  trap "chmod -R u+rwX -- ${(q)work} 2>/dev/null || true; rm -rf -- ${(q)work}; exit 130" INT
  trap "chmod -R u+rwX -- ${(q)work} 2>/dev/null || true; rm -rf -- ${(q)work}; exit 143" TERM

  mkdir -p "$Q3N_STORE"
  print -r -- "install-mod-$mod_id $$" >"$Q3N_BUSY"
  trap "rm -f -- ${(q)Q3N_BUSY}; chmod -R u+rwX -- ${(q)work} 2>/dev/null || true; rm -rf -- ${(q)work}" EXIT
  trap "rm -f -- ${(q)Q3N_BUSY}; chmod -R u+rwX -- ${(q)work} 2>/dev/null || true; rm -rf -- ${(q)work}; exit 130" INT
  trap "rm -f -- ${(q)Q3N_BUSY}; chmod -R u+rwX -- ${(q)work} 2>/dev/null || true; rm -rf -- ${(q)work}; exit 143" TERM

  zip_file="$work/mod.zip"
  if [[ -n "${Q3N_MOD_ARCHIVE_OVERRIDE:-}" ]]; then
    [[ "$Q3N_MOD_ARCHIVE_OVERRIDE" != *://* ]] || die "Q3N_MOD_ARCHIVE_OVERRIDE must be a local file path, not a URL"
    [[ -f "$Q3N_MOD_ARCHIVE_OVERRIDE" ]] || die "mod archive override file not found: $Q3N_MOD_ARCHIVE_OVERRIDE"
    cp -f "$Q3N_MOD_ARCHIVE_OVERRIDE" "$zip_file" || die "could not read mod archive override: $Q3N_MOD_ARCHIVE_OVERRIDE"
  else
    whence -p curl >/dev/null || die "curl is not on the PATH"
    say "downloading $MOD_CAT_NAME ($MOD_CAT_SIZE) from $MOD_CAT_URL"
    curl -fSL --proto '=https' --proto-redir '=https' --tlsv1.2 \
      --connect-timeout 20 --max-time 600 --max-filesize 314572800 \
      -o "$zip_file" "$MOD_CAT_URL" || die "download failed for $MOD_CAT_NAME"
  fi

  validate_mod_zip "$zip_file" "$MOD_CAT_TARGET" "$MOD_CAT_LAYOUT"

  dst_mod="$Q3N_HOME/$MOD_CAT_TARGET"
  [[ ! -L "$Q3N_HOME" ]] || die "refusing to install into symlinked Quake3 home: $Q3N_HOME"
  [[ ! -L "$dst_mod" ]] || die "refusing to install into symlinked mod directory: $dst_mod"
  [[ ! -e "$dst_mod" || -d "$dst_mod" ]] || die "mod target path is not a directory: $dst_mod"
  mkdir -p "$Q3N_HOME"

  stage_work=$(mktemp -d "$Q3N_HOME/.q3n-mod.XXXXXX") || die "could not create staging directory in $Q3N_HOME"
  trap "rm -f -- ${(q)Q3N_BUSY}; chmod -R u+rwX -- ${(q)work} ${(q)stage_work} 2>/dev/null || true; rm -rf -- ${(q)work} ${(q)stage_work}" EXIT
  trap "rm -f -- ${(q)Q3N_BUSY}; chmod -R u+rwX -- ${(q)work} ${(q)stage_work} 2>/dev/null || true; rm -rf -- ${(q)work} ${(q)stage_work}; exit 130" INT
  trap "rm -f -- ${(q)Q3N_BUSY}; chmod -R u+rwX -- ${(q)work} ${(q)stage_work} 2>/dev/null || true; rm -rf -- ${(q)work} ${(q)stage_work}; exit 143" TERM

  stage_root="$stage_work/stage"
  mkdir -p "$stage_root"
  if [[ "$MOD_CAT_LAYOUT" == prefix ]]; then
    unzip -q -o -d "$stage_root" "$zip_file" </dev/null || die "failed to extract $MOD_CAT_NAME archive"
  else
    mkdir -p "$stage_root/$MOD_CAT_TARGET"
    unzip -q -o -d "$stage_root/$MOD_CAT_TARGET" "$zip_file" </dev/null || die "failed to extract $MOD_CAT_NAME archive"
  fi

  [[ -z "$(find "$stage_root" -type l 2>/dev/null)" ]] || die "archive extracted a forbidden symlink"
  [[ -z "$(find "$stage_root" ! -type f ! -type d 2>/dev/null)" ]] || die "archive extracted a forbidden special file"

  local -a staged_top=("$stage_root"/*(ND))
  (( $#staged_top == 1 )) && [[ -d "$staged_top[1]" && "${(L)staged_top[1]:t}" == "$MOD_CAT_TARGET" ]] || \
    die "extracted archive layout did not match expected $MOD_CAT_TARGET/ directory"
  stage_mod="$staged_top[1]"
  mod_dir_has_valid_pk3 "$stage_mod" || die "extracted $MOD_CAT_NAME archive contains no valid .pk3 files"

  find "$stage_mod" -type d -exec chmod 0755 {} + || die "could not normalize staged directory permissions"
  find "$stage_mod" -type f -exec chmod 0644 {} + || die "could not normalize staged file permissions"

  if [[ ! -e "$dst_mod" && ! -L "$dst_mod" ]]; then
    if [[ "$mod_id" == cpma ]]; then
      write_cpma_4k_superhud "$stage_mod"
    fi
    mv "$stage_mod" "$dst_mod" || die "could not place $MOD_CAT_NAME into $dst_mod"
  else
    merge_staged_mod_dir "$stage_mod" "$dst_mod"
    if [[ "$mod_id" == cpma ]]; then
      write_cpma_4k_superhud "$dst_mod"
    fi
  fi
  say "installed $MOD_CAT_NAME into $dst_mod"
}

bundle_ready() {
  [[ -x "$Q3N_APP/Contents/MacOS/launch" && -x "$Q3N_APP/Contents/MacOS/$Q3N_CLIENT_EXE" && -f "$Q3N_APP/Contents/Info.plist" && -f "$Q3N_APP/Contents/Resources/launcher.conf" ]] || return 1
  [[ "$UNAME_S" != Darwin || -f "$Q3N_APP/Contents/Resources/q3mtl.metallib" ]]
}

data_status() {
  local chosen=$(conf_get source) folder=$(conf_get folder) busy=$(busy_now) d ready=0 base_paks=0 ta_paks=0 ta_ready=0
  local tried=$(conf_get folder_tried) imported_from=""
  local folder_state=none folder_message="" folder_paks=0 folder_ta=0 copying=""
  local in_use_path="" in_use_label="" home_cfg_present=no
  local -a MODS_IDS=()
  local MODS_TA_OK=0 MODS_COUNT=0 MODS_IDS_CSV="" MODS_LIST_PIPE=""
  depot_state
  ta_depot_state
  steam_state
  ta_steam_state
  discover_config
  local d_ta_ready=0 home_ta_paks=0
  d=$(data_dir)
  if [[ -n "$d" ]]; then
    base_paks=$(count_valid_paks "$d" baseq3 8)
    ta_paks=$(count_valid_paks "$d" missionpack 3)
    if has_missionpack "$d"; then
      d_ta_ready=1
      ta_ready=1
    fi
  fi
  if has_missionpack "$Q3N_HOME"; then
    ta_ready=1
    home_ta_paks=$(count_valid_paks "$Q3N_HOME" missionpack 3)
    if (( ! d_ta_ready || home_ta_paks > ta_paks )); then
      ta_paks=$home_ta_paks
    fi
  fi
  has_data "$Q3N_CURRENT" && ready=1
  discover_mods "$d"

  if (( ready )); then
    in_use_path=$(conf_get source_path)
    in_use_label=$(conf_get source_label)
    [[ -n "$in_use_path" ]] || in_use_path="$d"
    if [[ -z "$in_use_label" ]]; then
      case "$chosen" in
        depot|steam) in_use_label="Steam (macOS)" ;;
        folder)      in_use_label="Existing Quake III Arena folder" ;;
      esac
    fi
  fi
  if [[ -f "$Q3N_HOME/baseq3/q3config.cfg" || -f "$Q3N_HOME/baseq3/autoexec.cfg" ]]; then
    home_cfg_present=yes
  fi

  has_data "$Q3N_IMPORTED" && imported_from=$folder
  [[ "$busy" != use-folder ]] || copying="$Q3N_IMPORTED.new"
  [[ "$busy" != use-steam ]] || copying="$Q3N_STEAM_COPY.new"
  [[ "$busy" != use-depot ]] || copying="$Q3N_DEPOT_COPY.new"
  if [[ "$busy" == use-folder ]]; then
    folder_state=importing
    folder=${tried:-$folder}
  elif [[ -n "$(conf_get folder_error)" ]]; then
    folder_state=missing
    folder_message=$(conf_get folder_error)
    folder=$tried
  elif has_data "$Q3N_IMPORTED"; then
    folder_state=ok
    folder_paks=9
    if has_missionpack "$Q3N_IMPORTED"; then
      folder_ta=1
      folder_message="baseq3 pak0.pk3..pak8.pk3 and Team Arena missionpack found."
    else
      folder_message="baseq3 pak0.pk3..pak8.pk3 found."
    fi
  else
    folder=""
  fi

  local sel_mod=$(pref_get mod)
  print -r -- "ready=$ready"
  print -r -- "source=$chosen"
  print -r -- "data=$d"
  print -r -- "baseq3_ready=$( (( base_paks == 9 )) && print 1 || print 0 )"
  print -r -- "baseq3_paks=$base_paks"
  print -r -- "missionpack_ready=$ta_ready"
  print -r -- "missionpack_paks=$ta_paks"
  print -r -- "in_use_path=$in_use_path"
  print -r -- "in_use_label=$in_use_label"
  print -r -- "depot=$DEPOT_IS"
  print -r -- "depot_dir=$DEPOT_DIR"
  print -r -- "depot_paks=$DEPOT_PAKS"
  print -r -- "depot_bytes=$DEPOT_BYTES"
  print -r -- "depot_copied=$( has_data "$Q3N_DEPOT_COPY" && print 1 || print 0 )"
  print -r -- "depot_message=$(conf_get depot_error)"
  print -r -- "steam=$STEAM_IS"
  print -r -- "steam_dir=$STEAM_FOUND_DIR"
  print -r -- "steam_paks=$STEAM_PAKS"
  print -r -- "steam_copied=$( has_data "$Q3N_STEAM_COPY" && print 1 || print 0 )"
  print -r -- "steam_message=$(conf_get steam_error)"
  print -r -- "steam_app=$(steam_app_state)"
  print -r -- "ta_depot=$TA_DEPOT_IS"
  print -r -- "ta_depot_dir=$TA_DEPOT_DIR"
  print -r -- "ta_depot_paks=$TA_DEPOT_PAKS"
  print -r -- "ta_steam=$TA_STEAM_IS"
  print -r -- "ta_steam_dir=$TA_STEAM_DIR"
  print -r -- "ta_steam_paks=$TA_STEAM_PAKS"
  print -r -- "folder=$folder"
  print -r -- "folder_state=$folder_state"
  print -r -- "folder_message=$folder_message"
  print -r -- "folder_paks=$folder_paks"
  print -r -- "folder_missionpack=$folder_ta"
  print -r -- "imported_from=$imported_from"
  print -r -- "import_bytes=$( [[ -n "$copying" ]] && tree_bytes "$copying" || print 0 )"
  print -r -- "import_total=$( [[ -n "$copying" ]] && conf_get import_total || print 0 )"
  print -r -- "home_dir=$Q3N_HOME"
  print -r -- "mods_dir=$Q3N_HOME"
  print -r -- "mod_selected=$sel_mod"
  print -r -- "mod_selected_name=$(mod_display_name "$sel_mod")"
  print -r -- "mods_count=$MODS_COUNT"
  print -r -- "mods_ids=$MODS_IDS_CSV"
  print -r -- "mods_list=$MODS_LIST_PIPE"
  emit_mod_catalog_status "$d"
  print -r -- "home_config_present=$home_cfg_present"
  print -r -- "home_config_dir=$Q3N_HOME/baseq3"
  print -r -- "detected_config_dir=$DETECTED_CONFIG_DIR"
  print -r -- "detected_config_label=$DETECTED_CONFIG_LABEL"
  print -r -- "detected_config_count=$DETECTED_CONFIG_COUNT"
  print -r -- "imported_config_from=$(kv_get "$Q3N_CONFIG_CONF" config_source)"
  print -r -- "pro_defaults_applied=$(kv_get "$Q3N_CONFIG_CONF" pro_defaults)"
  print -r -- "pref_fps=$(pref_get fps)"
  print -r -- "pref_metal_hud=$(pref_get metal_hud)"
  print -r -- "pref_skip_launcher=$(pref_get skip_launcher)"
  print -r -- "pref_debug_logging=$(pref_get debug_logging)"
  print -r -- "pref_mod=$sel_mod"
  print -r -- "bundle_dir=$Q3N_APP"
  print -r -- "bundle_ready=$( bundle_ready && print 1 || print 0 )"
  print -r -- "busy=$busy"
}

bundle_defaults() {
  case "${Q3N_BUNDLE:-checkout}" in
    checkout)
      BUNDLE_ROOT="$WORK" BUNDLE_DOWNLOADS="$DOWNLOADS" BUNDLE_LOGS="$LOGS" BUNDLE_UPDATES="$WORK/updates"
      BUNDLE_WORK="$Q3N_WORK" BUNDLE_STORE="$Q3N_STORE" BUNDLE_HOME="$Q3N_HOME"
      BUNDLE_DATA=(
        "$Q3N_DEPOT_COPY"
        "$Q3N_STEAM_COPY"
        "$Q3N_IMPORTED"
      ) ;;
    shared)
      local -a dirs=()
      dirs=("${(@f)$(env -u QOM_ROOT -u QL_WORK -u QL_LOGS -u QL_DOWNLOADS QOM_SHARED=1 HOME='${HOME}' zsh -fc 'source "$1"; print -rl -- "$WORK" "$DOWNLOADS" "$LOGS" "$GAMES_DIR/quake3"' platform "$([[ -f "${${(%):-%x}:A:h}/platform.zsh" ]] && print -r -- "${${(%):-%x}:A:h}/platform.zsh" || print -r -- "$SHARED/scripts/platform.zsh")")}")
      [[ $#dirs == 4 && -z "${(M)dirs:#^\$\{HOME\}/*}" ]] || die "scripts/platform.zsh did not say where the shared folders are"
      BUNDLE_ROOT="$dirs[1]" BUNDLE_DOWNLOADS="$dirs[2]" BUNDLE_LOGS="$dirs[3]"
      BUNDLE_UPDATES="${dirs[2]:h}/updates"
      BUNDLE_WORK="$dirs[4]" BUNDLE_STORE='${Q3N_WORK}/data' BUNDLE_HOME='${HOME}/Library/Application Support/Quake3'
      BUNDLE_DATA=() ;;
    *) die "Q3N_BUNDLE is checkout, shared, pack or app" ;;
  esac
}

build_firststart() {
  local b="$ROOT/app/build.zsh"
  [[ "$UNAME_S" == Darwin && -z "${Q3N_FIRSTSTART:-}" && -f "$b" ]] || return 0
  no_game
  say "the first-start window (app)"
  zsh "$b" >"$LOGS/q3-native-build-firststart.log" 2>&1 ||
    { tail -20 "$LOGS/q3-native-build-firststart.log" >&2; die "the first-start window does not build: $LOGS/q3-native-build-firststart.log (Q3N_FIRSTSTART=0 builds the bundle without it)"; }
}

firststart_dir() {
  local d=""
  if (( ${+Q3N_FIRSTSTART} )); then
    d="$Q3N_FIRSTSTART"
  else
    d="$ROOT/app/.build"
  fi
  [[ -n "$d" && "$d" != 0 && -x "$d/FirstStart" ]] && print -r -- "$d"
}

put_firststart() {
  local app="${1:-$Q3N_APP}" from f here="${${(%):-%x}:A:h}"
  local bin="$app/Contents/MacOS" res="$app/Contents/Resources"
  from=$(firststart_dir) || {
    if [[ -d "$app" ]]; then
      rm -rf "$bin/FirstStart" "$app/Contents/Frameworks" "$res/Fonts" "$res/Art" "$res/scripts" "$res/first-start.conf"
    fi
    return 1
  }
  rm -rf "$bin/FirstStart" "$app/Contents/Frameworks" "$res/Fonts" "$res/Art" "$res/scripts" "$res/first-start.conf"
  mkdir -p "$bin" "$res/Fonts" "$res/Art" "$res/scripts"
  cp -f "$from/FirstStart" "$bin/FirstStart" || die "the first-start window does not copy from $from"
  for f in "$from"/Resources/Fonts/*(N.); do cp -f "$f" "$res/Fonts/"; done
  for f in q3-background.jpg q3-logo.png; do
    [[ ! -f "$from/Resources/Art/$f" ]] || cp -f "$from/Resources/Art/$f" "$res/Art/$f"
  done
  cp -p "$here/q3-native.zsh" "$res/scripts/q3-native.zsh" || die "scripts/q3-native.zsh does not copy into the bundle"
  local csrc="$here/common.zsh"; [[ -f "$csrc" ]] || csrc="$SHARED/scripts/common.zsh"
  cp -p "$csrc" "$res/scripts/common.zsh" || die "scripts/common.zsh does not copy into the bundle"
  print -rl -- "game=quake3" "script=scripts/q3-native.zsh" >"$res/first-start.conf"
}

check_sign_prereqs() {
  local need_ent=${1:-0}
  if (( need_ent )) && [[ ! -f "$Q3N_ENTITLEMENTS" ]]; then
    die "game Mach-O signing requires entitlements file (Q3N_ENTITLEMENTS=$Q3N_ENTITLEMENTS)"
  fi
}

sign_item() {
  local target=$1 with_entitlements=${2:-0}
  local -a args=(--force --sign "$Q3N_SIGN_IDENTITY")
  if (( with_entitlements )) || [[ "$Q3N_SIGN_IDENTITY" != "-" ]]; then
    args+=(--options runtime)
  fi
  [[ "$Q3N_SIGN_IDENTITY" == "-" ]] || args+=(--timestamp)
  if (( with_entitlements )); then
    check_sign_prereqs 1
    args+=(--entitlements "$Q3N_ENTITLEMENTS")
  fi
  codesign "${args[@]}" "$target"
}

SPARKLE_LICENSE=
put_sparkle() {
  local fw="$Q3N_APP/Contents/Frameworks/Sparkle.framework" dir from="" f
  local bin="$Q3N_APP/Contents/MacOS"
  rm -rf "$Q3N_APP/Contents/Frameworks"
  [[ -n "$(otool -L "$bin/FirstStart" 2>/dev/null | grep 'Sparkle.framework' || true)" || -n "${Q3N_FEED_URL:-}" ]] || return 0
  if [[ -n "${Q3N_SPARKLE:-}" ]]; then
    from="$Q3N_SPARKLE/Sparkle.framework" SPARKLE_LICENSE="$Q3N_SPARKLE/LICENSE"
  elif dir=$(firststart_dir) && [[ -d "$dir/Frameworks/Sparkle.framework" ]]; then
    from="$dir/Frameworks/Sparkle.framework"
    SPARKLE_LICENSE=("$SHARED"/.cache/sparkle-*/LICENSE(N[1]))
  elif [[ -f "$SHARED/scripts/sparkle.zsh" ]]; then
    source "$SHARED/scripts/sparkle.zsh"
    local cache="$Q3N_WORK/cache"
    [[ ! -d "$ROOT/app" ]] || cache="$SHARED/.cache"
    dir=$(sparkle_dir "$cache") || die "Sparkle is not there"
    from="$dir/Sparkle.framework" SPARKLE_LICENSE="$dir/LICENSE"
  fi
  [[ -d "$from" ]] || die "Sparkle.framework not found (Q3N_SPARKLE, FirstStart build, or scripts/release/sparkle.zsh)"
  mkdir -p "$Q3N_APP/Contents/Frameworks"
  ditto "$from" "$fw" || die "Sparkle.framework does not copy"
  rm -rf "$fw/XPCServices" "$fw/Versions/B/XPCServices"
  if [[ -f "$bin/FirstStart" ]]; then
    [[ -n "$(otool -l "$bin/FirstStart" | grep '@executable_path/../Frameworks' || true)" ]] ||
      install_name_tool -add_rpath @executable_path/../Frameworks "$bin/FirstStart" || die "FirstStart takes no @executable_path/../Frameworks rpath"
  fi
  for f in "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" "$fw"; do
    sign_item "$f" 0 >/dev/null 2>&1 || die "$f does not sign"
  done
}

put_licenses() {
  local res="$Q3N_APP/Contents/Resources"
  local to="$res/Licenses" f
  rm -rf "$to"; mkdir -p "$to"
  [[ ! -f "$Q3N_Q3E_SRC/COPYING.txt" ]] || cp "$Q3N_Q3E_SRC/COPYING.txt" "$to/Quake3e-GPL-2.0.txt"
  [[ ! -f "$Q3N_SDL3_SRC/LICENSE.txt" ]] || cp "$Q3N_SDL3_SRC/LICENSE.txt" "$to/SDL3-zlib.txt"
  [[ ! -f "$SHARED/applauncher/LICENSE" ]] || cp "$SHARED/applauncher/LICENSE" "$to/applauncher-LGPL-2.1.txt"
  [[ ! -f "$SHARED/kit/LICENSE" ]] || cp "$SHARED/kit/LICENSE" "$to/launcher-kit-MIT.txt"
  [[ -z "${SPARKLE_LICENSE:-}" || ! -f "$SPARKLE_LICENSE" ]] || cp "$SPARKLE_LICENSE" "$to/Sparkle-LICENSE.txt"
  for f in "$SHARED"/kit/Resources/Fonts/*OFL*.txt(N[1]); do
    [[ ! -d "$res/Fonts" ]] || cp "$f" "$to/BarlowCondensed-OFL.txt"
  done
  {
    print -r -- "What is in this app, and under which licence"
    print -r -- ""
    print -r -- "Contents/MacOS/$Q3N_CLIENT_EXE, Contents/Resources/q3mtl.metallib"
    print -r -- "  Quake3e ($Q3_URL) at commit $Q3_COMMIT, with patches/quake3e and q3mtl (native Metal 3 backend)."
    print -r -- "  GNU General Public License, version 2 or later: Quake3e-GPL-2.0.txt."
    print -r -- "  Statically linked SDL3 ($Q3_SDL3_URL) at commit $Q3_SDL3_COMMIT (Metal-only): SDL3-zlib.txt."
    [[ ! -f "$to/applauncher-LGPL-2.1.txt" ]] || print -r -- "Contents/MacOS/launch: applauncher (GNU Lesser General Public License, version 2.1 or later: applauncher-LGPL-2.1.txt)."
    [[ ! -f "$to/launcher-kit-MIT.txt" ]] || print -r -- "Contents/MacOS/FirstStart: shared SwiftUI launcher kit (MIT License: launcher-kit-MIT.txt)."
    [[ ! -f "$to/BarlowCondensed-OFL.txt" ]] || print -r -- "Contents/Resources/Fonts: Barlow Condensed (BarlowCondensed-OFL.txt)."
    [[ ! -d "$Q3N_APP/Contents/Frameworks/Sparkle.framework" ]] || print -r -- "Contents/Frameworks/Sparkle.framework: Sparkle (Sparkle-LICENSE.txt)."
  } >"$to/README.txt"
}

put_icon() {
  [[ "$UNAME_S" == Darwin ]] || return 0
  local doc="$ROOT/release/AppIcon.icon" out="${Q3N_PROBE_DIR:-$Q3N_BUILD}/icon"
  if [[ ! -f "$doc/icon.json" ]]; then
    (( Q3N_RELEASE )) && die "the app has no icon document ($doc)"
    say "warning: no icon document at $doc; skipping icon compilation"
    return 0
  fi
  if ! xcrun -f actool >/dev/null 2>&1; then
    (( Q3N_RELEASE )) && die "the app requires xcrun actool to compile $doc"
    say "warning: xcrun actool is unavailable; skipping icon compilation"
    return 0
  fi
  mkdir -p "$LOGS"
  rm -rf "$out"; mkdir -p "$out"
  if ! xcrun actool "$doc" --compile "$out" --platform macosx --minimum-deployment-target 15.0 \
    --app-icon AppIcon --output-partial-info-plist "$out/partial.plist" >"$LOGS/q3-native-build-icon.log" 2>&1 || \
    [[ ! -f "$out/Assets.car" || ! -f "$out/AppIcon.icns" ]]; then
    cat "$LOGS/q3-native-build-icon.log" >&2
    (( Q3N_RELEASE )) && die "the app has no icon ($doc did not compile)"
    say "warning: $doc did not compile; continuing without icon"
    return 0
  fi
  mkdir -p "$Q3N_APP/Contents/Resources"
  cp -f "$out/Assets.car" "$out/AppIcon.icns" "$Q3N_APP/Contents/Resources/"
}

write_bundle() {
  local window=0
  bundle_defaults
  mkdir -p "$Q3N_APP/Contents/MacOS" "$Q3N_APP/Contents/Resources"
  ! put_firststart "$Q3N_APP" || window=1
  local minimum="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
  if (( window )) && [[ "$minimum" == <->.<-> ]] && (( minimum < 15.0 )); then minimum=15.0; fi
  local short="${Q3N_APP_VERSION}-dev" number=${Q3_COMMIT[1,8]} more=""
  if (( Q3N_RELEASE )); then
    short=$Q3N_APP_VERSION number=$Q3N_APP_VERSION
    more+="  <key>CFBundleDevelopmentRegion</key><string>en</string>"$'\n'
    more+="  <key>LSArchitecturePriority</key><array><string>arm64</string></array>"$'\n'
    more+="  <key>NSHumanReadableCopyright</key><string>Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake III Arena is a trademark of id Software LLC. Built from Quake3e (GPL-2.0) and q3mtl.</string>"$'\n'
  fi
  if (( Q3N_RELEASE )) || [[ -f "$ROOT/release/AppIcon.icon/icon.json" ]]; then
    more+="  <key>CFBundleIconFile</key><string>AppIcon</string>"$'\n'"  <key>CFBundleIconName</key><string>AppIcon</string>"$'\n'
  fi
  if [[ -n "${Q3N_FEED_URL:-}" ]]; then
    (( window )) || die "Q3N_FEED_URL needs a first-start window (Q3N_FIRSTSTART) to check and offer updates"
    [[ "${Q3N_ED_PUBLIC_KEY:-}" == [A-Za-z0-9+/=]## ]] || die "Q3N_FEED_URL needs Q3N_ED_PUBLIC_KEY (Sparkle's public key)"
    [[ "$Q3N_FEED_URL" == https://[A-Za-z0-9._~/-]## ]] || die "Q3N_FEED_URL is not an https address: $Q3N_FEED_URL"
    more+="  <key>SUFeedURL</key><string>$Q3N_FEED_URL</string>"$'\n'"  <key>SUPublicEDKey</key><string>$Q3N_ED_PUBLIC_KEY</string>"$'\n'
    more+="  <key>SUEnableAutomaticChecks</key><false/>"$'\n'"  <key>SUVerifyUpdateBeforeExtraction</key><true/>"$'\n'
    more+="  <key>SUAllowsAutomaticUpdates</key><false/>"$'\n'"  <key>SUAutomaticallyUpdate</key><false/>"$'\n'
  fi
  cat >"$Q3N_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$Q3N_BUNDLE_NAME</string>
  <key>CFBundleDisplayName</key><string>$Q3N_BUNDLE_NAME</string>
  <key>CFBundleIdentifier</key><string>$Q3N_BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>launch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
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
    plutil -lint -s "$Q3N_APP/Contents/Info.plist" || die "$Q3N_APP/Contents/Info.plist is not a valid property list"
  fi
  printf 'APPL????' >"$Q3N_APP/Contents/PkgInfo"
  cc -O2 ${=LAUNCHER_ARCH} -Wall -Wextra -ffile-prefix-map="$ROOT/"= -ffile-prefix-map="$SHARED/"= -o "$Q3N_APP/Contents/MacOS/launch" "$SHARED/applauncher/applauncher.c" || die "the bundle's launcher does not compile"
  {
    print -r -- "# written by scripts/q3-native.zsh bundle"
    print -r -- "run $Q3N_CLIENT_EXE"
    print -r -- "env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
    print -r -- "env Q3M_PRESENT=async"
    print -r -- "env Q3M_ONE_ON_ITS_WAY=1"
    print -r -- "env Q3N_FPS=125"
    print -r -- "env QOM_LOGS=$BUNDLE_LOGS"
    print -r -- "env QL_WORK=$BUNDLE_ROOT"
    print -r -- "env QL_DOWNLOADS=$BUNDLE_DOWNLOADS"
    print -r -- "env Q3N_WORK=$BUNDLE_WORK"
    print -r -- "env Q3N_STORE=$BUNDLE_STORE"
    print -r -- "env Q3N_HOME=$BUNDLE_HOME"
    print -r -- 'env Q3N_APP=${APPLAUNCHER_FOLDER}/../..'
    print -r -- 'env Q3M_METALLIB=${APPLAUNCHER_FOLDER}/../Resources/q3mtl.metallib'
    print -r -- 'log ${QOM_LOGS}/q3-native.log'
    if (( window )); then
      print -r -- "window FirstStart"
      print -r -- "env APPLAUNCHER_WINDOW=1"
    fi
    if (( window )) && [[ -n "${Q3N_FEED_URL:-}" ]] && grep -q '"window-if"' "$SHARED/applauncher/applauncher.c"; then
      print -r -- "env QOM_UPDATE_AVAILABLE=$BUNDLE_UPDATES/quake3-native.available"
      print -r -- 'window-if ${QOM_UPDATE_AVAILABLE}'
      print -r -- "daily $BUNDLE_UPDATES/quake3-native.checked|FirstStart --check-updates"
      print -r -- "before \${APPLAUNCHER_FOLDER}/../Resources/scripts/q3-native.zsh|daily-check|$BUNDLE_UPDATES/quake3-native.checked|\${APPLAUNCHER_FOLDER}/FirstStart"
    fi
    print -rl -- "arg +set" "arg fs_basepath" "arg-folder-with baseq3/pak0.pk3|\${Q3N_DATA:-}|\${Q3N_STORE}/current${BUNDLE_DATA:+|}${(j:|:)BUNDLE_DATA}"
    print -rl -- "arg +set" "arg fs_homepath" 'arg ${Q3N_HOME}'
    print -rl -- "arg +set" "arg cl_renderer" "arg metal"
    print -rl -- "arg-unless Q3N_FPS_IN_ARGS +set" "arg-unless Q3N_FPS_IN_ARGS com_maxfps" 'arg-unless Q3N_FPS_IN_ARGS ${Q3N_FPS}'
    print -r -- "args-env Q3N_LAUNCH_ARGS"
    print -rl -- "arg +set" "arg r_swapInterval" "arg 0"
    print -rl -- "arg +set" "arg r_fullscreen" "arg 1"
    print -rl -- "arg +set" "arg r_mode" "arg -2"
  } >"$Q3N_APP/Contents/Resources/launcher.conf"
}

q3n_bundle_template_stamp() (
  cd "$ROOT"
  local -a files=(
    app/*.swift(N) app/build.zsh
    app/Resources/Art/q3-background.jpg(N.) app/Resources/Art/q3-logo.png(N.)
    ../shared/kit/Sources/*.swift(N) ../shared/kit/launcher-sources.list(N.) ../shared/kit/LICENSE(N.) ../shared/kit/Resources/Fonts/*(N.)
    ../shared/applauncher/applauncher*(N.) ../shared/applauncher/LICENSE(N.) release/AppIcon.icon/**/*(N.)
    ../shared/scripts/platform.zsh ../shared/scripts/sparkle.zsh
    "$Q3N_APP/Contents/Info.plist" "$Q3N_APP/Contents/Resources"/{launcher,first-start}.conf
  )
  if [[ -n "${Q3N_FIRSTSTART:-}" ]]; then
    files+=("$Q3N_FIRSTSTART/FirstStart" "$Q3N_FIRSTSTART"/Resources/**/*(N.))
  fi
  {
    print -rl -- "$Q3N_RELEASE" "$Q3N_BUNDLE_ID" "$Q3N_BUNDLE_NAME" "$Q3N_APP_VERSION" \
      "$Q3_COMMIT" "$Q3_SDL3_COMMIT" "$Q3N_SIGN_IDENTITY" "${MACOSX_DEPLOYMENT_TARGET:-}" \
      "${Q3N_FEED_URL:-}" "${Q3N_ED_PUBLIC_KEY:-}" "${Q3N_SPARKLE:-}" "${FIRSTSTART_SPARKLE:-}" \
      "$functions[write_bundle]" "$functions[put_firststart]" "$functions[bundle_defaults]" \
      "$functions[put_icon]" "$functions[put_sparkle]" "${files[@]}"
    git hash-object --no-filters -- "${files[@]}"
  } | sha256_of -
)

q3n_can_restage() {
  local bin="$Q3N_APP/Contents/MacOS" res="$Q3N_APP/Contents/Resources" stamp
  [[ "${Q3N_BUNDLE:-}" == shared && "${Q3N_FIRSTSTART:-}" != 0 &&
     -x "$bin/launch" && -x "$bin/FirstStart" && -s "$res/.q3n-template-stamp" &&
     -s "$res/Assets.car" && -s "$res/AppIcon.icns" ]] || return 1
  stamp=$(q3n_bundle_template_stamp) || return 1
  [[ "$(<"$res/.q3n-template-stamp")" == "$stamp" ]] &&
    codesign --verify --deep --strict "$Q3N_APP"
}

cmd_bundle() {
  [[ -x "$Q3N_CLIENT_BIN" ]] || die "client binary missing ($Q3N_CLIENT_BIN): run scripts/q3-native.zsh build"
  if [[ "$UNAME_S" == Darwin ]]; then
    [[ -f "$Q3N_METALLIB" ]] || die "q3mtl.metallib missing ($Q3N_METALLIB): run scripts/q3-native.zsh build"
    check_sign_prereqs 1
  fi
  [[ -n "${Q3N_PROBE_DIR:-}" ]] || ! q3_running || die "Quake III Arena is running: stop it before bundling"
  no_game
  acquire_lock
  mkdir -p "$LOGS"
  local bin="$Q3N_APP/Contents/MacOS" res="$Q3N_APP/Contents/Resources" fast=0
  if [[ "$UNAME_S" == Darwin && "${1:-}" == --fast ]] && q3n_can_restage; then
    fast=1
    say "fast restage: reusing FirstStart"
    cp -p "$ROOT/scripts/"{q3-native,common}.zsh "$res/scripts/"
  else
    build_firststart
    rm -f "$res/.q3n-template-stamp"
    write_bundle
  fi
  cp -f "$Q3N_CLIENT_BIN" "$bin/$Q3N_CLIENT_EXE"
  chmod +x "$bin/$Q3N_CLIENT_EXE"

  if [[ "$UNAME_S" == Darwin ]]; then
    cp -f "$Q3N_METALLIB" "$res/q3mtl.metallib"
    [[ "$(LC_ALL=C head -c 4 "$res/q3mtl.metallib")" == "MTLB" ]] || die "$res/q3mtl.metallib does not have MTLB header"

    local f
    for f in "$bin/$Q3N_CLIENT_EXE" "$bin/launch"; do
      [[ "$(lipo -archs "$f")" == "arm64" ]] || die "${f:t} arch is not arm64: $(lipo -archs "$f")"
      if otool -L "$f" | grep -iE 'OpenGL(ES)?\.framework|/libGL[^a-z]|/libEGL|/libGLES|MoltenVK|libvulkan|libglmt|libSDL|SDL[23]\.framework' >&2; then
        die "${f:t} links a forbidden OpenGL/Vulkan/glmt/dynamic-SDL library (above)"
      fi
      if otool -L "$f" | tail -n +2 | grep -v -E '^[[:space:]]+(/usr/lib/|/System/Library/)' >&2; then
        die "${f:t} links a non-system library (above)"
      fi
    done
    if ! otool -L "$bin/$Q3N_CLIENT_EXE" | grep -qF '/usr/lib/libcurl.4.dylib'; then
      die "$Q3N_CLIENT_EXE does not link Apple system /usr/lib/libcurl.4.dylib"
    fi
    if nm -u "$bin/$Q3N_CLIENT_EXE" | grep -E '(^| )_?(SDL_GL_[A-Za-z0-9_]*|SDL_Vulkan_[A-Za-z0-9_]*|glX[A-Za-z0-9_]*|vk[A-Za-z0-9_]*|VK[A-Za-z0-9_]*|glmt_[A-Za-z0-9_]*)(@|$| )' >&2; then
      die "$Q3N_CLIENT_EXE references forbidden OpenGL/Vulkan/glmt/SDL_GL/SDL_Vulkan symbols (above)"
    fi

    strip -S "$bin/$Q3N_CLIENT_EXE" >/dev/null 2>&1 || die "$Q3N_CLIENT_EXE does not strip"
    (( fast )) || strip -x "$bin/launch" >/dev/null 2>&1 || die "launch does not strip"
    sign_item "$bin/$Q3N_CLIENT_EXE" 1 >/dev/null 2>&1 || die "$Q3N_CLIENT_EXE does not sign"
    (( fast )) || sign_item "$bin/launch" 0 >/dev/null 2>&1 || die "launch does not sign"
    if (( ! fast )) && [[ -f "$bin/FirstStart" ]]; then
      strip -x "$bin/FirstStart" >/dev/null 2>&1 || die "FirstStart does not strip"
      put_sparkle
      sign_item "$bin/FirstStart" 0 >/dev/null 2>&1 || die "FirstStart does not sign"
    fi
    if [[ "${Q3N_BUNDLE:-checkout}" == shared ]]; then
      if LC_ALL=C grep -a -F -e "$HOME/" -e "$Q3N_WORK/" -e "$ROOT/" \
           "$Q3N_APP/Contents/Info.plist" "$res/launcher.conf" "$res/first-start.conf"(N) >/dev/null 2>&1; then
        die "shared bundle config still names a folder of this Mac"
      fi
    fi
    local commit
    commit=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || print none)
    [[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ]] || commit="$commit with changes"
    {
      print -r -- "Quake3e ${Q3_COMMIT[1,8]}, SDL3 ${Q3_SDL3_COMMIT[1,8]}, q3mtl $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown), built $(date '+%F %T') (darwin-aarch64)"
      print -r -- "commit $commit"
      (( ! Q3N_RELEASE )) || print -r -- "app $Q3N_APP_VERSION"
      [[ ! -d "$Q3N_APP/Contents/Frameworks/Sparkle.framework" ]] || print -r -- "sparkle ${SPARKLE_VERSION:-bundled}"
    } >"$res/VERSION"
    if (( ! fast )); then
      put_licenses
      put_icon
      if [[ "${Q3N_BUNDLE:-}" == shared && -x "$bin/FirstStart" ]]; then
        q3n_bundle_template_stamp >"$res/.q3n-template-stamp"
      fi
    fi
    if (( Q3N_RELEASE )); then
      [[ -f "$bin/FirstStart" ]] || die "the standalone app needs the first-start window (Q3N_FIRSTSTART)"
      [[ -f "$res/Assets.car" && -f "$res/AppIcon.icns" ]] || die "the standalone app has no icon ($ROOT/release/AppIcon.icon did not compile)"
      [[ -z "${Q3N_FEED_URL:-}" || -d "$Q3N_APP/Contents/Frameworks/Sparkle.framework" ]] || die "Q3N_FEED_URL is set, and no Sparkle.framework was staged"
    fi
    sign_item "$Q3N_APP" 0 >"$LOGS/q3-native-codesign.log" 2>&1 || { cat "$LOGS/q3-native-codesign.log" >&2; die "$Q3N_APP does not sign"; }
    check_macos_target "$Q3N_APP"
    codesign --verify --deep --strict "$Q3N_APP" >>"$LOGS/q3-native-codesign.log" 2>&1 || { cat "$LOGS/q3-native-codesign.log" >&2; die "$Q3N_APP's signature does not verify"; }
    if (( fast )); then
      local errors
      errors=$(source "$ROOT/scripts/release/quake3-native.zsh" && release_check "$Q3N_APP")
      [[ -z "$errors" ]] || die "$errors"
    fi
  else
    [[ ! -f "$Q3N_METALLIB" ]] || cp -f "$Q3N_METALLIB" "$res/q3mtl.metallib"
    if ldd "$bin/$Q3N_CLIENT_EXE" 2>/dev/null | grep -iE 'libGL(\.so|X)|libEGL|libGLES|libvulkan|libglmt|libSDL' >&2; then
      die "$Q3N_CLIENT_EXE links a forbidden OpenGL/Vulkan/glmt/dynamic-SDL library (above)"
    fi
    print -r -- "Quake3e ${Q3_COMMIT[1,8]}, SDL3 ${Q3_SDL3_COMMIT[1,8]}, q3mtl $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown), built $(date '+%F %T') ($Q3N_PLATFORM-$Q3N_ARCH)" >"$res/VERSION"
    put_licenses
  fi
  say "bundled $Q3N_APP ($(head -1 "$res/VERSION"))"
}

rotate_log_file() {
  local base=$1 i
  [[ -s "$base" ]] || return 0
  for (( i = 4; i >= 2; i-- )); do
    [[ ! -e "$base.$((i - 1))" ]] || mv -f "$base.$((i - 1))" "$base.$i"
  done
  mv -f "$base" "$base.1"
}

rotate_logs() {
  mkdir -p "$LOGS"
  rotate_log_file "$LOGS/q3-native.log"
  : >"$LOGS/q3-native.log"
  rotate_log_file "$LOGS/flip-trace.log"
}

cmd_launch() {
  local fps_opt="" mod_opt=""
  while (( $# > 0 )); do
    case "$1" in
      --fps)
        (( $# >= 2 )) || die "usage: q3-native.zsh launch [--fps 125|0] [--mod <id>] [--] [+args...]"
        fps_opt=$2; shift 2 ;;
      --mod)
        (( $# >= 2 )) || die "usage: q3-native.zsh launch [--fps 125|0] [--mod <id>] [--] [+args...]"
        mod_opt=$2; shift 2 ;;
      --)
        shift; break ;;
      *)
        break ;;
    esac
  done

  q3_running && die "Quake III Arena is already running"
  local busy=$(busy_now)
  [[ -z "$busy" ]] || die "$busy is still running: wait for it before launching Quake III Arena"
  local data=$(data_dir)
  [[ -n "$data" ]] || die "no Quake III Arena baseq3/pak0.pk3..pak8.pk3 found: run scripts/q3-native.zsh source; use depot | use steam | use folder <dir>"

  local fps="${fps_opt:-${Q3N_FPS:-$(pref_get fps)}}"
  pref_valid fps "$fps" || die "invalid fps '$fps' (expected 125 or 0)"
  local mod="${mod_opt:-${Q3N_MOD:-$(pref_get mod)}}"
  pref_valid mod "$mod" || die "invalid mod '$mod'"
  local hud="${MTL_HUD_ENABLED:-$(pref_get metal_hud)}"
  local dbg="${Q3M_DEBUG:-$(pref_get debug_logging)}"

  if [[ "${(L)mod}" != baseq3 ]]; then
    if [[ "${(L)mod}" == missionpack ]]; then
      has_missionpack "$data" || has_missionpack "$Q3N_HOME" || die "Team Arena (missionpack/pak0.pk3) is not installed"
    else
      mod_dir_has_valid_pk3 "$data/$mod" || mod_dir_has_valid_pk3 "$Q3N_HOME/$mod" || die "mod '$mod' has no valid .pk3 in $Q3N_HOME/$mod or $data/$mod"
    fi
  fi

  local exe=""
  if [[ -n "${Q3N_LAUNCH_BIN:-}" ]]; then
    exe="$Q3N_LAUNCH_BIN"
  elif [[ -x "$Q3N_APP/Contents/MacOS/$Q3N_CLIENT_EXE" ]]; then
    exe="$Q3N_APP/Contents/MacOS/$Q3N_CLIENT_EXE"
  elif [[ -x "$Q3N_CLIENT_BIN" ]]; then
    exe="$Q3N_CLIENT_BIN"
  else
    die "Quake3e client binary not found: run scripts/q3-native.zsh build"
  fi
  [[ -x "$exe" ]] || die "launch executable is not executable: $exe"

  local -a env_vars=(
    "Q3M_PRESENT=${Q3M_PRESENT:-async}"
    "Q3M_ONE_ON_ITS_WAY=${Q3M_ONE_ON_ITS_WAY:-1}"
    "SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
  )
  local v
  if [[ "$hud" == 1 ]]; then
    env_vars+=("MTL_HUD_ENABLED=1")
  fi
  if [[ "$dbg" == 1 ]]; then
    env_vars+=("Q3M_DEBUG=1" "Q3M_STATS=${Q3M_STATS:-250}" "Q3M_FLIP_TRACE=${Q3M_FLIP_TRACE:-$LOGS/flip-trace.log}")
  fi
  for v in Q3M_METALLIB Q3M_BACKEND Q3M_PRESENT_LEAD Q3M_INPLACE_GAMMA Q3M_MEMORYLESS_DEPTH Q3M_FORCE_PRESENT_PASS MTL_DEBUG_LAYER MTL_SHADER_VALIDATION SDL_VIDEODRIVER SDL_AUDIODRIVER; do
    [[ -z "${(P)v:-}" ]] || env_vars+=("$v=${(P)v}")
  done

  local -a launch_args=(+set com_maxfps "$fps")
  if [[ "${(L)mod}" != baseq3 ]]; then
    launch_args+=(+set fs_game "$mod")
  fi
  if [[ "${(L)mod}" == cpma && -f "$Q3N_HOME/cpma/hud/q3mac4k.cfg" && ! -f "$Q3N_HOME/cpma/q3config.cfg" ]]; then
    launch_args+=(+set ch_file q3mac4k)
  fi
  if [[ "$dbg" == 1 ]]; then
    launch_args+=(+set logfile 2)
  fi

  local -a direct_args=(
    +set fs_basepath "$data"
    +set fs_homepath "$Q3N_HOME"
    +set cl_renderer metal
    "${launch_args[@]}"
    +set r_swapInterval 0
  )
  if [[ "${Q3N_WINDOW:-}" == <->x<-> ]]; then
    direct_args+=(+set r_fullscreen 0 +set r_mode -1 +set r_customwidth "${Q3N_WINDOW%x*}" +set r_customheight "${Q3N_WINDOW#*x}")
  else
    direct_args+=(+set r_fullscreen 1 +set r_mode -2)
  fi
  direct_args+=("$@")

  rotate_logs
  mkdir -p "$Q3N_HOME/baseq3" "$LOGS"
  print -r -- "=== $(date '+%F %T') $exe ${direct_args[*]}" >>"$LOGS/q3-native.log"

  local conf="$Q3N_APP/Contents/Resources/launcher.conf"
  if [[ "$UNAME_S" == Darwin && "${Q3N_LAUNCH_DIRECT:-0}" != 1 && -z "${Q3N_LAUNCH_BIN:-}" && -x "$Q3N_APP/Contents/MacOS/launch" && -f "$conf" ]]; then
    local e
    local -a open_env=()
    env_vars+=(
      "APPLAUNCHER_PLAY=1"
      "Q3N_DATA=$data"
      "Q3N_HOME=$Q3N_HOME"
      "QOM_LOGS=$LOGS"
      "Q3N_FPS=$fps"
      "Q3N_FPS_IN_ARGS=1"
      "Q3N_LAUNCH_ARGS=${(j: :)launch_args}"
    )
    for e in "${env_vars[@]}"; do open_env+=(--env "$e"); done
    ${Q3N_TEST_OPEN:-open} -n -a "$Q3N_APP" "${open_env[@]}" --args "$@" || die "macOS does not open $Q3N_APP"
    return 0
  fi

  if [[ "${Q3N_LAUNCH_FOREGROUND:-0}" == 1 ]]; then
    ( cd "$Q3N_HOME" && env "${env_vars[@]}" "$exe" "${direct_args[@]}" </dev/null >>"$LOGS/q3-native.log" 2>&1 )
  else
    ( cd "$Q3N_HOME" && env "${env_vars[@]}" nohup "$exe" "${direct_args[@]}" </dev/null >>"$LOGS/q3-native.log" 2>&1 & )
  fi
}

collect_report_ours() {
  local f=$1 p a app_base="${Q3N_APP:t}"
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
    "$Q3N_APP"/*) return 0 ;;
    *.app/*)
      a=${p%%.app/*}; a=${a##*/}.app
      case "$a" in
        "Quake III Native.app"|"Quake III Arena Native.app"|"Quake3Native.app"|"$app_base") return 0 ;;
        *) return 1 ;;
      esac ;;
  esac
  return 0
}

collect_crash_list() {
  local diag=$1 f sz mt n=0 total=0 max_n=10 max_bytes=5000000 max_file=3000000
  [[ -d "$diag" ]] || return 0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    mt=$(file_mtime "$f")
    sz=$(file_size "$f")
    print -r -- "$mt"$'\t'"$sz"$'\t'"$f"
  done < <(find "$diag" -maxdepth 1 -type f \
    \( -name 'quake3e*' -o -name 'FirstStart*' -o -name 'Quake III Native*' -o -name 'Quake III Arena Native*' -o -name 'Quake3Native*' \) \
    \( -name '*.ips' -o -name '*.crash' -o -name '*.hang' -o -name '*.spin' \) \
    -mtime -7 2>/dev/null || true) | LC_ALL=C sort -t $'\t' -k1,1rn -k3 | while IFS=$'\t' read -r _ sz f; do
    collect_report_ours "$f" || continue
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

collect_session_report() {
  local log=$1
  if [[ ! -f "$log" ]]; then
    print -r -- "No q3-native.log found."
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
    /q3mtl: init complete / {
      inits++
      init_dev = kv($0, "device")
      init_mode = kv($0, "mode")
      init_size = kv($0, "size")
      init_lib = kv($0, "metallib")
      init_load = kv($0, "metallib_load_ms")
      init_depth = kv($0, "depth_storage")
      init_inplace = kv($0, "inplace_gamma")
      ab = num(kv($0, "alloc_bytes"))
      if (ab > vram_peak_bytes) vram_peak_bytes = ab
      if (ab / 1048576.0 > vram_peak_mb) vram_peak_mb = ab / 1048576.0
      next
    }
    /q3mtl: stats / {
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
      fr50 = num(kv($0, "frame_p50")); frame_p50_sum += fr50
      if (sw == 1 || fr50 > frame_p50_max) frame_p50_max = fr50
      fr99 = num(kv($0, "frame_p99"))
      if (sw == 1 || fr99 > frame_p99_max) frame_p99_max = fr99
      sa = num(kv($0, "submit_avg")); sub_avg_sum += sa
      if (sw == 1 || sa > sub_avg_max) sub_avg_max = sa
      sp99 = num(kv($0, "submit_p99"))
      if (sw == 1 || sp99 > sub_p99_max) sub_p99_max = sp99
      amb = num(kv($0, "alloc"))
      if (amb > vram_peak_mb) vram_peak_mb = amb
      if (match($0, /alloc=[0-9.]+MB \([0-9]+\)/)) {
        t = substr($0, RSTART, RLENGTH)
        sub(/^[^(]*\(/, "", t); sub(/\)$/, "", t)
        if (t + 0 > vram_peak_bytes) vram_peak_bytes = t + 0
      }
      next
    }
    /q3mtl: shutdown complete / {
      shuts++
      shut_frames += num(kv($0, "frames"))
      shut_draws += num(kv($0, "draws"))
      pp = num(kv($0, "present_pass")); present_pass += pp
      pb = num(kv($0, "present_bypass")); present_bypass += pb
      pi = num(kv($0, "present_inplace")); present_inplace += pi
      pt = num(kv($0, "pso_total")); if (pt > pso_total) pso_total = pt
      pa = num(kv($0, "pso_after_frame1")); pso_after1 += pa
      last_threads = num(kv($0, "presenter_threads"))
      ab = num(kv($0, "alloc_bytes"))
      if (ab > vram_peak_bytes) vram_peak_bytes = ab
      next
    }
    /q3mtl: command buffer error/ {
      cb_err++
      if (cb_err <= 5) cb_lines[cb_err] = $0
    }
    END {
      if (!inits && !sw && !shuts && !cb_err) {
        print "No q3mtl stats recorded in q3-native.log (enable Debug logging in the launcher for detailed frame stats)."
        exit 0
      }
      print "Quake III Native session report (from q3-native.log)"
      if (inits) {
        printf "Init (%d): device=\"%s\" mode=%s size=%s metallib=%s load=%s depth=%s inplace_gamma=%s\n", \
          inits, init_dev, init_mode, init_size, init_lib, init_load, init_depth, init_inplace
      } else {
        print "Init: none recorded"
      }
      if (sw) {
        printf "Stats windows: %d (frames=%d, shown=%d, dropped=%d, late=%d)\n", sw, tot_frames, tot_shown, tot_dropped, tot_late
        printf "FPS: avg=%.1f min=%.1f max=%.1f\n", fps_sum / sw, fps_min, fps_max
        printf "GPU ms: avg=%.2f (max_window=%.2f) p99_max=%.2f worst=%.2f\n", gpu_avg_sum / sw, gpu_avg_max, gpu_p99_max, gpu_worst_max
        printf "Flip ms: p50_avg=%.2f (p50_max=%.2f) p99_max=%.2f\n", flip_p50_sum / sw, flip_p50_max, flip_p99_max
        printf "Frame ms: p50_avg=%.2f (p50_max=%.2f) p99_max=%.2f\n", frame_p50_sum / sw, frame_p50_max, frame_p99_max
        printf "Submit ms: avg=%.2f (max_window=%.2f) p99_max=%.2f\n", sub_avg_sum / sw, sub_avg_max, sub_p99_max
      } else {
        print "Stats windows: 0"
      }
      printf "VRAM peak: %.2f MB (%d bytes)\n", vram_peak_mb, vram_peak_bytes
      if (shuts) {
        printf "Shutdown (%d): frames=%d draws=%d pso_total=%d pso_after_frame1=%d presenter_threads=%d\n", \
          shuts, shut_frames, shut_draws, pso_total, pso_after1, last_threads
        printf "Present paths: present_pass=%d present_bypass=%d present_inplace=%d\n", \
          present_pass, present_bypass, present_inplace
      } else {
        print "Shutdown: none recorded"
      }
      printf "Command buffer errors: %d\n", cb_err
      for (i = 1; i <= cb_err && i <= 5; i++) print "  " cb_lines[i]
    }' "$log"
}

collect_graphics_settings() {
  local dir="$Q3N_HOME/baseq3" f="$Q3N_HOME/baseq3/q3config.cfg"
  if [[ ! -f "$f" ]]; then
    print -r -- "none (no q3config.cfg in Q3N_HOME/baseq3)"
    return 0
  fi
  print -r -- "[q3config.cfg]"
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
      allow = (lk ~ /^r_[a-z0-9_]+$/ || lk ~ /^com_maxfps[a-z0-9_]*$/ || \
        lk == "com_hunkmegs" || lk == "com_busywait" || lk == "cl_renderer" || \
        lk == "cl_allowdownload" || lk == "snaps" || lk == "cl_maxpackets" || \
        lk == "cl_timenudge" || lk == "sv_fps" || lk == "in_mouse" || \
        lk == "m_filter" || lk == "cg_fov" || lk == "cg_shadows" || lk ~ /^s_sdl[a-z0-9_]*$/)
      if (!allow || lk ~ /password|token|cdkey|q3key|guid|key/) { skipped++; next }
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
}

collect_gpu_errors() {
  local work=$1 skip_sys=$2
  local gpu_hours=2 gpu_lines=50 metal_lines=20 gpu_timeout=60 gpu_grace=5
  local unified_log="${Q3N_COLLECT_UNIFIED_LOG:-/usr/bin/log}"
  print -r -- "GPU errors in macOS unified log, the last $gpu_hours hours (until $(date '+%F %T %z'))"
  if [[ ( "$skip_sys" == 1 || "$UNAME_S" != Darwin ) && -z "${Q3N_COLLECT_UNIFIED_LOG:-}" ]]; then
    print -r -- "skipped (non-macOS or Q3N_COLLECT_SKIP_SYS=1)"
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
    OR ((process == "quake3e.aarch64" OR process == "FirstStart") AND (messageType == error OR messageType == fault)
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
    { name = $4; sub(/\[.*/, "", name); ours = (name == "quake3e.aarch64" || name == "FirstStart") }
    name == "kernel" {
      sender = $5; if (sender !~ /^\([A-Za-z0-9_.-]+\)$/) sender = "(AGX)"
      body = $0; for (i = 1; i <= 5; i++) sub(/^[^ ]+ +/, "", body); body = tolower(body)
      kind = body ~ /restart|reset|recover/ ? "GPU restart" : body ~ /fault/ ? "GPU fault" : \
        body ~ /timeout|timed out|hang|stall/ ? "GPU timeout" : body ~ /error|fail/ ? "GPU error" : "other"
      gpu[++g] = $1 " " $2 " " $3 " kernel " sender ": " kind (body ~ /quake3e/ ? ", names quake3e" : "")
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
      s = "IOGPUMetalError: " (total + 0) " in Quake III Native"
      if (other) s = s ", " other " in other apps"
      print s; print s >summary
      for (i = 1; i <= keys; i++) print "  " order[i] ": " n[order[i]] ", " first[order[i]] " to " last[order[i]]
      print ""
      print "Last " lines " GPU error and AGX driver lines:"
      if (!g) print "  none"
      for (i = (g > lines ? g - lines + 1 : 1); i <= g; i++) print gpu[i]
      print ""
      print "Last " mlines " other Metal errors in Quake III Native (" (m + 0) " total):"
      if (!m) print "  none"
      for (i = (m > mlines ? m - mlines + 1 : 1); i <= m; i++) print metal[i]
    }' "$work/gpu-log"
}

collect_player_names() {
  local f
  for f in "$Q3N_HOME"/baseq3/q3config.cfg "$Q3N_HOME"/*/q3config.cfg(N.); do
    [[ -f "$f" ]] || continue
    LC_ALL=C awk '
      { sub(/\r$/, "") }
      /^[ \t]*[Ss][Ee][Tt][Aa]?[ \t]+[Nn][Aa][Mm][Ee][ \t]+/ {
        line = $0
        sub(/^[ \t]*[Ss][Ee][Tt][Aa]?[ \t]+[Nn][Aa][Mm][Ee][ \t]+/, "", line)
        sub(/[ \t]+$/, "", line)
        if (substr(line, 1, 1) == "\"" && substr(line, length(line), 1) == "\"" && length(line) >= 2) {
          line = substr(line, 2, length(line) - 2)
        }
        if (length(line) >= 2) print line
        stripped = line
        gsub(/\^[0-9A-Za-z]/, "", stripped)
        gsub(/^[ \t]+|[ \t]+$/, "", stripped)
        if (length(stripped) >= 2 && stripped != line) print stripped
      }' "$f"
  done | LC_ALL=C awk '
    { l = tolower($0) }
    length($0) >= 2 && l !~ /^(admin|user|users|mac|test|game|guest|root|home|apple|steam|shared|quake|quake3|quake3e|metal|native|player|layer|async|error|frame|stats|window|console)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq
}

collect_q3keys() {
  local f val
  for f in "$Q3N_HOME"/baseq3/q3key "$Q3N_HOME"/missionpack/q3key "$Q3N_HOME"/*/q3key(N.); do
    [[ -f "$f" && -r "$f" ]] || continue
    val=$(head -n 1 "$f" 2>/dev/null | tr -d '\r\n ' || true)
    [[ ${#val} -ge 8 ]] || continue
    print -r -- "$val"
    if [[ ${#val} -ge 16 ]]; then
      print -r -- "${val[1,16]}"
      print -r -- "${val[1,4]}-${val[5,8]}-${val[9,12]}-${val[13,16]}"
    fi
  done | sort -u
}

collect_redact() {
  local hosts_long=$1 hosts_short=$2 users_file=$3 full_name=$4 players_long=$5 players_short=$6 keys_file=$7 drop_chat=${8:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q3N_R_HOME="$hpath" Q3N_R_FULLNAME="$full_name" \
  LC_ALL=C awk -v hlong="$hosts_long" -v hshort="$hosts_short" -v ufile="$users_file" \
      -v plong="$players_long" -v pshort="$players_short" -v kfile="$keys_file" -v dropchat="$drop_chat" '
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
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/) return 1
      if (s ~ /\^7(\^[0-9A-Za-z])?[ \t]*:[ \t]/) return 1
      if (s ~ /^[ \t]*(\^[0-9A-Za-z])?\([^)]+\)([ \t]*\([^)]+\))?[ \t]*(\^[0-9A-Za-z])?:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team|tell|tell_target|tell_attacker)[ \t]+/) return 1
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
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(rconpassword|g_password|password|token|cl_cdkey|cdkey|q3key|cl_guid)[ \t]+/)) {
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
      while (match(ls, /\\(password|g_password|rconpassword|token|cl_cdkey|cdkey|q3key|cl_guid)\\/)) {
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
      secret_key = "(password|rconpassword|g_password|passwd|pwd|token|ticket|session|secret|" \
        "cl_cdkey|cdkey|q3key|cl_guid|crashreporterkey|deviceidentifierforvendor|bootsessionuuid|sleepwakeuuid)[\"\047]?[ \t]*[:=][ \t]*[\"\047]?"
      secret_value = "^[^\"\047&,; \t}]+"
      u_pfx = "/Users/"; h_pfx = "/home/"
      u_rep = u_pfx "USER"; h_rep = h_pfx "USER"
      ue_pfx = "\\\\/Users\\\\/"; he_pfx = "\\\\/home\\\\/"
      ue_rep = "\\/Users\\/USER"; he_rep = "\\/home\\/USER"
      home = ENVIRON["Q3N_R_HOME"]
      fullname = ENVIRON["Q3N_R_FULLNAME"]
      split("admin user users mac test game guest root home apple steam shared quake quake3 quake3e metal native", w, " ")
      for (i in w) common[w[i]] = 1
      nu = 0; while ((getline l < ufile) > 0) if (l != "") users[++nu] = l
      nl = 0; while ((getline l < hlong) > 0) if (l != "") lit[++nl] = l
      ns = 0; while ((getline l < hshort) > 0) if (l != "") sh[++ns] = l
      npl = 0; while ((getline l < plong) > 0) if (l != "") plit[++npl] = l
      nps = 0; while ((getline l < pshort) > 0) if (l != "") psh[++nps] = l
      nk = 0; while ((getline l < kfile) > 0) if (l != "") keys[++nk] = l
    }
    {
      line = tolower($0)
      if (line ~ /serial number|hardware uuid|provisioning udid/) next
      if (dropchat && is_chat($0)) next
      s = $0
      if (home != "" && home != "/") {
        s = rep_path(s, home, "~", "/")
        hesc = home; gsub(/\//, "\\/", hesc)
        if (hesc != home) s = rep_path(s, hesc, "~", "\\")
      }
      gsub(u_pfx "[^/ \"\047<>:]+", u_rep, s)
      gsub(h_pfx "[^/ \"\047<>:]+", h_rep, s)
      gsub(ue_pfx "[^\\\\/ \"\047<>:]+", ue_rep, s)
      gsub(he_pfx "[^\\\\/ \"\047<>:]+", he_rep, s)
      for (i = 1; i <= nu; i++) {
        if (length(users[i]) >= 2 && !(tolower(users[i]) in common)) s = rep(s, users[i], "USER", 1)
      }
      if (length(fullname) >= 3) s = rep(s, fullname, "NAME", 1)
      for (i = 1; i <= npl; i++) s = rep(s, plit[i], "PLAYER", 0)
      for (i = 1; i <= nps; i++) s = rep(s, psh[i], "PLAYER", 1)
      for (i = 1; i <= nk; i++) s = rep(s, keys[i], "REDACTED", 0)
      for (i = 1; i <= nl; i++) s = rep(s, lit[i], "HOST", 0)
      for (i = 1; i <= ns; i++) s = rep(s, sh[i], "HOST", 1)
      gsub(/7656119[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/, "STEAMID", s)
      gsub(/\[U:1:[0-9]+\]/, "[U:1:STEAMID]", s)
      gsub(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)?/, "REDACTED", s)
      s = secrets(s)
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
  local file=$1 hosts_long=$2 hosts_short=$3 users_file=$4 full_name=$5 players_long=$6 players_short=$7 keys_file=$8 check_chat=${9:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q3N_R_HOME="$hpath" Q3N_R_FULLNAME="$full_name" \
  LC_ALL=C awk -v hlong="$hosts_long" -v hshort="$hosts_short" -v ufile="$users_file" \
      -v plong="$players_long" -v pshort="$players_short" -v kfile="$keys_file" -v chkchat="$check_chat" '
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/) return 1
      if (s ~ /\^7(\^[0-9A-Za-z])?[ \t]*:[ \t]/) return 1
      if (s ~ /^[ \t]*(\^[0-9A-Za-z])?\([^)]+\)([ \t]*\([^)]+\))?[ \t]*(\^[0-9A-Za-z])?:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team|tell|tell_target|tell_attacker)[ \t]+/) return 1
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
      while (match(ls, /(password|rconpassword|g_password|token|cl_cdkey|cdkey|q3key|cl_guid)["\047]?[ \t]*[:=][ \t]*["\047]?/)) {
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
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(rconpassword|g_password|password|token|cl_cdkey|cdkey|q3key|cl_guid)[ \t]+/)) {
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
      while (match(ls, /\\(password|g_password|rconpassword|token|cl_cdkey|cdkey|q3key|cl_guid)\\/)) {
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
      u_pfx = "/Users/"; h_pfx = "/home/"
      ue_pfx = "\\/Users\\/"; he_pfx = "\\/home\\/"
      home = ENVIRON["Q3N_R_HOME"]
      fullname = ENVIRON["Q3N_R_FULLNAME"]
      nu = 0; while ((getline l < ufile) > 0) if (l != "") users[++nu] = l
      nl = 0; while ((getline l < hlong) > 0) if (l != "") lit[++nl] = l
      ns = 0; while ((getline l < hshort) > 0) if (l != "") sh[++ns] = l
      npl = 0; while ((getline l < plong) > 0) if (l != "") plit[++npl] = l
      nps = 0; while ((getline l < pshort) > 0) if (l != "") psh[++nps] = l
      nk = 0; while ((getline l < kfile) > 0) if (l != "") keys[++nk] = l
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
        if (users[i] != "USER" && (index(s, u_pfx users[i] "/") > 0 || index(s, h_pfx users[i] "/") > 0 || index(s, ue_pfx users[i] "\\/") > 0 || index(s, he_pfx users[i] "\\/") > 0)) { leaked = 1; exit 1 }
      }
      clean = s
      gsub(/HOST|NAME|PLAYER|USER|STEAMID|REDACTED|EMAIL|MAC-ADDRESS|IP/, "", clean)
      lclean = tolower(clean)
      for (i = 1; i <= nl; i++) if (index(lclean, tolower(lit[i])) > 0) { leaked = 1; exit 1 }
      for (i = 1; i <= ns; i++) if (has_word(clean, sh[i])) { leaked = 1; exit 1 }
      for (i = 1; i <= npl; i++) if (index(lclean, tolower(plit[i])) > 0) { leaked = 1; exit 1 }
      for (i = 1; i <= nps; i++) if (has_word(clean, psh[i])) { leaked = 1; exit 1 }
      for (i = 1; i <= nk; i++) if (index(lclean, tolower(keys[i])) > 0) { leaked = 1; exit 1 }
      if (length(fullname) >= 3 && has_word(clean, fullname)) { leaked = 1; exit 1 }
      if (s ~ /7656119[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/) { leaked = 1; exit 1 }
      if (s ~ /\[U:1:[0-9]+\]/) { leaked = 1; exit 1 }
      if (s ~ /eyJ[A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-][A-Za-z0-9_-]/) { leaked = 1; exit 1 }
      if (s ~ /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z][A-Za-z]+/) { leaked = 1; exit 1 }
      if (s ~ /[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]/) { leaked = 1; exit 1 }
      if (has_unredacted_secret(s)) { leaked = 1; exit 1 }
      if (has_unredacted_qsecret(s)) { leaked = 1; exit 1 }
      if (has_unredacted_infosecret(s)) { leaked = 1; exit 1 }
      if (has_ipv4(s)) { leaked = 1; exit 1 }
      if (has_ipv6(s)) { leaked = 1; exit 1 }
      if (chkchat && is_chat(s)) { leaked = 1; exit 1 }
    }
    END { exit leaked }' "$file"
}

collect_add_log() {
  local src=$1 dest_file=$2 max_bytes=$3 hdr_lines=$4 hosts_long=$5 hosts_short=$6 users_file=$7 full_name=$8 players_long=$9 players_short=${10} keys_file=${11} drop_chat=${12:-0}
  local sz
  [[ -f "$src" ]] || return 0
  mkdir -p "${dest_file:h}"
  sz=$(file_size "$src")
  if (( sz > max_bytes )); then
    {
      if (( hdr_lines > 0 )); then
        head -n "$hdr_lines" "$src" || true
        print -r -- "[Quake III Native: trimmed to header + last $((max_bytes / 1000000)) MB of ${src:t}]"
      else
        print -r -- "[Quake III Native: only the last $((max_bytes / 1000000)) MB of ${src:t}]"
      fi
      tail -c "$max_bytes" "$src" | LC_ALL=C awk 'NR > 1'
    } | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" "$drop_chat" >"$dest_file"
  else
    collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" "$drop_chat" <"$src" >"$dest_file"
  fi
}

collect_logs() {
  setopt localtraps
  local dest="${1:-${HOME:-}/Desktop}"
  local name="Quake-III-Native-logs-$(date +%Y-%m-%d-%H%M)"
  local work
  work=$(mktemp -d "${TMPDIR:-/tmp}/q3n-collect.XXXXXX") || die "could not create temporary directory"
  trap "rm -rf -- ${(q)work}" EXIT
  trap "rm -rf -- ${(q)work}; exit 130" INT
  trap "rm -rf -- ${(q)work}; exit 143" TERM

  local out="$work/$name"
  mkdir -p "$out/logs" "$out/crash-reports"

  local diag_dir="${Q3N_DIAG_DIR:-${HOME:-}/Library/Logs/DiagnosticReports}"
  local skip_sys="${Q3N_COLLECT_SKIP_SYS:-0}"
  local cur_user="${Q3N_COLLECT_USER:-${USER:-}}"
  local id_user
  id_user=$(id -un 2>/dev/null || true)
  local full_name="${Q3N_COLLECT_FULLNAME:-}"
  if [[ -z "$full_name" && "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
    full_name=$(id -F 2>/dev/null || true)
  fi

  local users_file="$work/users" hosts_long="$work/hosts-long" hosts_short="$work/hosts-short"
  local players_long="$work/players-long" players_short="$work/players-short" keys_file="$work/keys"
  {
    [[ -z "$cur_user" ]] || print -r -- "$cur_user"
    [[ -z "$id_user" ]] || print -r -- "$id_user"
  } | sort -u >"$users_file"

  collect_player_names >"$work/players"
  LC_ALL=C awk 'length($0) >= 4' "$work/players" >"$players_long"
  LC_ALL=C awk 'length($0) < 4' "$work/players" >"$players_short"
  collect_q3keys >"$keys_file"

  {
    [[ -z "${Q3N_COLLECT_HOSTNAME:-}" ]] || print -r -- "$Q3N_COLLECT_HOSTNAME"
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
    l !~ /^(admin|user|users|test|game|guest|root|home|apple|steam|shared|quake|quake3|quake3e|metal|native)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq >"$work/hosts"
  LC_ALL=C awk 'length($0) >= 4' "$work/hosts" >"$hosts_long"
  LC_ALL=C awk 'length($0) < 4' "$work/hosts" >"$hosts_short"

  local f sel_mod=$(pref_get mod)
  for f in "$LOGS/q3-native.log" "$LOGS/q3-native.log.1" "$LOGS/q3-native.log.2" "$LOGS/q3-native.log.3" "$LOGS/q3-native.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 20 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 1
  done
  for f in "$LOGS/flip-trace.log" "$LOGS/flip-trace.log.1" "$LOGS/flip-trace.log.2" "$LOGS/flip-trace.log.3" "$LOGS/flip-trace.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 5 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0
  done
  collect_add_log "$Q3N_HOME/baseq3/qconsole.log" "$out/logs/qconsole.log" 5000000 0 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 1
  if [[ "$sel_mod" != baseq3 && -f "$Q3N_HOME/$sel_mod/qconsole.log" ]]; then
    collect_add_log "$Q3N_HOME/$sel_mod/qconsole.log" "$out/logs/qconsole-$sel_mod.log" 5000000 0 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 1
  fi

  [[ ! -f "$Q3N_PREFS_CONF" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 <"$Q3N_PREFS_CONF" >"$out/prefs.conf"
  [[ ! -f "$Q3N_SOURCE_CONF" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 <"$Q3N_SOURCE_CONF" >"$out/source.conf"
  local ver_file=""
  if [[ -f "$Q3N_APP/Contents/Resources/VERSION" ]]; then
    ver_file="$Q3N_APP/Contents/Resources/VERSION"
  fi
  [[ -z "$ver_file" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 <"$ver_file" >"$out/VERSION"

  collect_session_report "$LOGS/q3-native.log" | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 >"$out/session-report.txt"
  collect_graphics_settings | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 >"$out/game-graphics-settings.txt"

  collect_crash_list "$diag_dir" >"$work/crash-list"
  : >"$work/crash-index"
  local kind payload zbase csz cts
  while IFS=$'\t' read -r kind payload; do
    case "$kind" in
      add)
        zbase=$(print -r -- "${payload:t}" | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0)
        collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 <"$payload" >"$out/crash-reports/$zbase"
        csz=$(file_size "$payload")
        cts=$(file_mtime_human "$payload")
        print -r -- "  $zbase ($cts, $(((csz + 999) / 1000)) KB)" >>"$work/crash-index" ;;
      skip)
        print -r -- "  left out: $payload" >>"$work/crash-index" ;;
    esac
  done <"$work/crash-list"

  collect_gpu_errors "$work" "$skip_sys" | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 >"$out/gpu-errors.txt"

  local plist="$Q3N_APP/Contents/Info.plist" d=$(data_dir)
  local -a MODS_IDS=()
  local MODS_TA_OK=0 MODS_COUNT=0 MODS_IDS_CSV="" MODS_LIST_PIPE=""
  discover_mods "$d"
  {
    print -r -- "Quake III Native logs, collected $(date '+%F %T %z')"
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
    print -r -- "Bundle: $([[ -d "$Q3N_APP" ]] && print present || print absent), exe=$([[ -x "$Q3N_APP/Contents/MacOS/$Q3N_CLIENT_EXE" ]] && print yes || print no), FirstStart=$([[ -x "$Q3N_APP/Contents/MacOS/FirstStart" ]] && print yes || print no), metallib=$([[ -f "$Q3N_APP/Contents/Resources/q3mtl.metallib" ]] && print yes || print no)"
    print -r -- "Data: ready=$(has_data "$Q3N_CURRENT" && print 1 || print 0), source=$(conf_get source), label=$(conf_get source_label), missionpack=$MODS_TA_OK"
    print -r -- "Mods: selected=$sel_mod ($(mod_display_name "$sel_mod")), discovered=$MODS_IDS_CSV"
    print -r -- "Prefs: fps=$(pref_get fps), metal_hud=$(pref_get metal_hud), skip_launcher=$(pref_get skip_launcher), debug_logging=$(pref_get debug_logging), mod=$sel_mod"
    if [[ "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
      if [[ -d "$Q3N_APP" ]]; then
        local cs
        if cs=$(codesign --verify --deep --strict "$Q3N_APP" 2>&1); then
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
    else
      print -r -- "System probes: skipped (non-macOS or Q3N_COLLECT_SKIP_SYS=1)"
    fi
    if [[ -z "${Q3N_SCREEN_LIMIT:-}" ]]; then
      print -r -- "Display limit now: not known (Collect Logs ran without the app, which reads it)"
    else
      print -r -- "$Q3N_SCREEN_LIMIT" | LC_ALL=C awk '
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
  } 2>&1 | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" 0 >"$out/system-info.txt"

  : >"$work/leaks"
  local rel chk_chat
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    f="$out/$rel"
    chk_chat=0
    case "$rel" in
      logs/q3-native.log|logs/q3-native.log.[1-4]|logs/qconsole*.log) chk_chat=1 ;;
    esac
    if ! collect_leak_check "$f" "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$keys_file" "$chk_chat"; then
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
    local fallback="$LOGS"
    if [[ -z "${QOM_LOGS:-}" && -z "${QL_LOGS:-}" && "$UNAME_S" == Darwin ]]; then
      fallback="${HOME:-}/Library/Logs/Quakes on Mac"
    fi
    mkdir -p "$fallback" 2>/dev/null || die "could not write log zip to $dest or $fallback"
    zip_path="$fallback/$name.zip"
    mv -f "$work/$name.zip" "$zip_path" || die "could not write log zip to $zip_path"
  fi
  print -r -- "$zip_path"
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

cmd_status() {
  dependency_paths
  local q3e_fetched=0 q3e_head="" q3e_pin_ok=0
  local ioq3_fetched=0 ioq3_head="" ioq3_pin_ok=0
  local sdl3_fetched=0 sdl3_head="" sdl3_pin_ok=0 sdl3_built=0
  local ded_built=0 client_built=0 metallib_built=0 qvm_tools_built=0 fixture_built=0 vmtest_built=0
  local -a avail=() applied=()

  if [[ -d "$Q3N_Q3E_SRC/.git" ]]; then
    q3e_fetched=1
    q3e_head=$(git -C "$Q3N_Q3E_SRC" rev-parse HEAD 2>/dev/null || true)
    [[ "$q3e_head" == "$Q3_COMMIT" ]] && q3e_pin_ok=1
  fi
  if [[ -d "$Q3N_IOQ3_SRC/.git" ]]; then
    ioq3_fetched=1
    ioq3_head=$(git -C "$Q3N_IOQ3_SRC" rev-parse HEAD 2>/dev/null || true)
    [[ "$ioq3_head" == "$IOQ3_COMMIT" ]] && ioq3_pin_ok=1
  fi
  if [[ -d "$Q3N_SDL3_SRC/.git" ]]; then
    sdl3_fetched=1
    sdl3_head=$(git -C "$Q3N_SDL3_SRC" rev-parse HEAD 2>/dev/null || true)
    [[ "$sdl3_head" == "$Q3_SDL3_COMMIT" ]] && sdl3_pin_ok=1
  fi
  [[ -f "$Q3N_SDL3_PREFIX/lib/libSDL3.a" ]] && sdl3_built=1

  avail=("$Q3N_PATCH_DIR"/*.patch(N))
  if [[ -s "$Q3N_Q3E_SRC/.q3n-patches" ]]; then
    applied=("${(@f)$(<"$Q3N_Q3E_SRC/.q3n-patches")}")
  fi
  [[ -x "$Q3N_DED_BIN" ]] && ded_built=1
  [[ -x "$Q3N_CLIENT_BIN" ]] && client_built=1
  [[ -f "$Q3N_METALLIB" ]] && metallib_built=1
  [[ -x "$Q3N_TOOLS/q3lcc" && -x "$Q3N_TOOLS/q3asm" ]] && qvm_tools_built=1
  [[ -f "$Q3N_FIXTURE/$Q3N_FIXTURE_GAME/z_q3m.pk3" ]] && fixture_built=1
  [[ -f "$Q3N_FIXTURE/vmtest/z_vmtest.pk3" ]] && vmtest_built=1

  print -r -- "platform=$Q3N_PLATFORM"
  print -r -- "arch=$Q3N_ARCH"
  print -r -- "work=$Q3N_WORK"
  print -r -- "quake3e_url=$Q3_URL"
  print -r -- "quake3e_pin=$Q3_COMMIT"
  print -r -- "quake3e_dir=$Q3N_Q3E_SRC"
  print -r -- "quake3e_fetched=$q3e_fetched"
  print -r -- "quake3e_head=$q3e_head"
  print -r -- "quake3e_pin_ok=$q3e_pin_ok"
  print -r -- "ioq3_url=$IOQ3_URL"
  print -r -- "ioq3_pin=$IOQ3_COMMIT"
  print -r -- "ioq3_dir=$Q3N_IOQ3_SRC"
  print -r -- "ioq3_fetched=$ioq3_fetched"
  print -r -- "ioq3_head=$ioq3_head"
  print -r -- "ioq3_pin_ok=$ioq3_pin_ok"
  print -r -- "sdl3_url=$Q3_SDL3_URL"
  print -r -- "sdl3_pin=$Q3_SDL3_COMMIT"
  print -r -- "sdl3_dir=$Q3N_SDL3_SRC"
  print -r -- "sdl3_fetched=$sdl3_fetched"
  print -r -- "sdl3_head=$sdl3_head"
  print -r -- "sdl3_pin_ok=$sdl3_pin_ok"
  print -r -- "sdl3_built=$sdl3_built"
  print -r -- "sdl3_lib=$Q3N_SDL3_PREFIX/lib/libSDL3.a"
  print -r -- "patches_dir=$Q3N_PATCH_DIR"
  print -r -- "patches_available=${#avail}"
  print -r -- "patches_applied_count=${#applied}"
  print -r -- "patches_applied=$( (( $#applied > 0 )) && print -r -- "${(j:,:)applied}" || print -r -- none )"
  print -r -- "ded_built=$ded_built"
  print -r -- "ded_bin=$Q3N_DED_BIN"
  print -r -- "client_built=$client_built"
  print -r -- "client_bin=$Q3N_CLIENT_BIN"
  print -r -- "metallib_built=$metallib_built"
  print -r -- "metallib_bin=$Q3N_METALLIB"
  print -r -- "qvm_tools_built=$qvm_tools_built"
  print -r -- "qvm_tools_dir=$Q3N_TOOLS"
  print -r -- "fixture_dir=$Q3N_FIXTURE"
  print -r -- "fixture_game=$Q3N_FIXTURE_GAME"
  print -r -- "fixture_pk3=$Q3N_FIXTURE/$Q3N_FIXTURE_GAME/z_q3m.pk3"
  print -r -- "fixture_built=$fixture_built"
  print -r -- "vmtest_pk3=$Q3N_FIXTURE/vmtest/z_vmtest.pk3"
  print -r -- "vmtest_built=$vmtest_built"
  data_status
}

verify_run() {
  say "${(j: :)@}"
  (( dry )) && return 0
  if [[ "$UNAME_S" == Darwin && "$1" != scripts/q3-native.zsh ]]; then
    no_game
    acquire_lock
    "$@"
    release_lock
  else
    "$@"
  fi
}

cmd_verify() {
  cd "$ROOT"
  local dry=0 base="" ref f changes area
  local -a requested=() all=(source engine renderer bundle ui release) selected=()
  while (( $# )); do
    case "$1" in
      --scope)
        shift
        [[ -n "${1:-}" && "$1" != --* ]] || die "missing verify scope"
        while (( $# )) && [[ "$1" != --* ]]; do requested+=("$1"); shift; done ;;
      --base) base=${2:?missing verify base}; shift 2 ;;
      --dry-run) dry=1; shift ;;
      *) die "usage: q3-native.zsh verify [--scope auto|source engine renderer bundle ui release|full] [--base ref] [--dry-run]" ;;
    esac
  done
  if [[ -z "$base" ]]; then
    for ref in origin/quake/q3-metal quake/q3-metal HEAD~1; do
      if git rev-parse --quiet --verify "$ref^{commit}" >/dev/null; then base=$ref; break; fi
    done
  fi
  if (( ! $#requested )) || [[ "$requested" == full ]]; then
    requested=("${all[@]}")
  elif [[ "$requested" == auto ]]; then
    [[ -n "$base" ]] || die "no verify base, pass --base"
    changes=$(git diff --no-renames --name-only "$base...HEAD" &&
              git diff --no-renames --name-only HEAD &&
              git ls-files --others --exclude-standard) || die "cannot classify changes against $base"
    requested=(source)
    for f in "${(@f)changes}"; do
      case "$f" in
        app/*) requested+=(ui bundle) ;;
        q3mtl/*|patches/quake3e/*|scripts/check-q3mtl-*) requested+=(engine renderer) ;;
        scripts/q3-native.zsh)
          requested+=(engine bundle release)
          [[ "$UNAME_S" != Darwin ]] || requested+=(renderer) ;;
        scripts/test-q3-native-bundle.zsh) requested+=(bundle) ;;
        scripts/q3-native-fixture.py|tests/q3vm/*|scripts/test-q3-vm.zsh) requested+=(engine) ;;
        release/*|scripts/release*|scripts/test-release.zsh) requested+=(release) ;;
        docs/*|*.md|scripts/test-q3-native-source.zsh|scripts/check-q3-isolation.zsh|"") ;;
        *) requested=("${all[@]}") ;;
      esac
    done
  fi
  for area in "$requested[@]"; do
    (( all[(Ie)$area] )) || die "invalid verify scope: $area"
  done
  for area in "$all[@]"; do
    (( ! requested[(Ie)$area] )) || selected+=("$area")
  done
  say "verify scopes: $selected"
  if (( requested[(I)source] )); then
    verify_run scripts/check-q3-isolation.zsh ${base:+"$base"}
    verify_run scripts/test-q3-native-source.zsh
  fi
  if (( requested[(I)engine] )); then verify_run scripts/q3-native.zsh fetch; fi
  if (( requested[(I)source] || requested[(I)renderer] )); then
    if (( ! requested[(I)engine] )) && [[ ! -f "$Q3N_Q3E_SRC/code/renderervk/vk.h" ]]; then
      verify_run scripts/q3-native.zsh fetch
    fi
    verify_run scripts/check-q3mtl-shim.zsh "$Q3N_Q3E_SRC"
    verify_run scripts/check-q3mtl-shaders.zsh "$Q3N_Q3E_SRC"
    verify_run scripts/check-q3mtl-drift.zsh
  fi
  if (( requested[(I)engine] )); then
    for f in build-ded build-client fixture jit-test defaults-check; do verify_run scripts/q3-native.zsh "$f"; done
  fi
  if (( requested[(I)renderer] )) && [[ "$UNAME_S" == Darwin ]]; then
    verify_run make -C q3mtl/tools check OUT_DIR="$Q3N_BUILD/shadercheck" METALLIB="$Q3N_METALLIB"
    for f in shot feature-check restart-test; do verify_run scripts/q3-native.zsh "$f"; done
  fi
  if (( requested[(I)ui] )) && [[ "$UNAME_S" == Darwin ]]; then
    verify_run app/build.zsh
    verify_run app/test-handover.zsh
  fi
  if (( requested[(I)bundle] )); then
    verify_run scripts/test-q3-native-bundle.zsh
    [[ "$UNAME_S" != Darwin ]] || verify_run scripts/q3-native.zsh bundle
  fi
  if (( requested[(I)release] )); then
    verify_run scripts/test-release.zsh quake3-native
    verify_run scripts/test-release.zsh quakelive-native
    verify_run scripts/test-ql-native-source.zsh
  fi
}

case "${1:-}" in
  verify)            shift; cmd_verify "$@" ;;
  fetch)             shift; (( $# == 0 )) || die "usage: q3-native.zsh fetch"; cmd_fetch ;;
  build)             shift; (( $# == 0 )) || die "usage: q3-native.zsh build"; cmd_build_client ;;
  build-ded)         shift; (( $# == 0 )) || die "usage: q3-native.zsh build-ded"; cmd_build_ded ;;
  build-client)      shift; (( $# == 0 )) || die "usage: q3-native.zsh build-client"; cmd_build_client ;;
  bundle)            shift; [[ $# == 0 || ( $# == 1 && "$1" == --fast ) ]] || die "usage: q3-native.zsh bundle [--fast]"; cmd_bundle "$@" ;;
  bundle-conf)       shift; (( $# == 0 )) || die "usage: q3-native.zsh bundle-conf"; Q3N_FIRSTSTART="${Q3N_FIRSTSTART:-0}"; write_bundle ;;
  bundle-window)     shift; put_firststart "${1:?usage: q3-native.zsh bundle-window <bundle>}" || die "no built first-start window (Q3N_FIRSTSTART=<its build folder>)" ;;
  source)            shift; (( $# == 0 )) || die "usage: q3-native.zsh source"; data_status ;;
  use)               shift; use_source "$@" ;;
  import)            shift; cmd_import "$@" ;;
  check)             shift; [[ "${1:-}" == folder ]] || die "usage: q3-native.zsh check folder <dir>"; check_folder "${2:-}" ;;
  import-config)     shift; (( $# <= 1 )) || die "usage: q3-native.zsh import-config [dir]"; import_config "${1:-}" ;;
  apply-defaults)    shift; (( $# == 0 )) || die "usage: q3-native.zsh apply-defaults"; cmd_apply_defaults ;;
  sync-config)       shift; (( $# == 0 )) || die "usage: q3-native.zsh sync-config"; cmd_sync_config ;;
  mods)              shift; (( $# == 0 )) || die "usage: q3-native.zsh mods"; cmd_mods ;;
  mods-dir)          shift; (( $# == 0 )) || die "usage: q3-native.zsh mods-dir"; cmd_mods_dir ;;
  open-mods)         shift; (( $# == 0 )) || die "usage: q3-native.zsh open-mods"; cmd_open_mods ;;
  mod-catalog)       shift; (( $# == 0 )) || die "usage: q3-native.zsh mod-catalog"; cmd_mod_catalog ;;
  install-mod)       shift; (( $# == 1 )) || die "usage: q3-native.zsh install-mod <cpma|cpma-mappack|osp|defrag>"; cmd_install_mod "$1" ;;
  prefs)             shift; cmd_prefs "$@" ;;
  set-fps)           shift; (( $# == 1 )) || die "usage: q3-native.zsh set-fps 125|0"; cmd_set_pref fps "$1" ;;
  set-hud)           shift; (( $# == 1 )) || die "usage: q3-native.zsh set-hud 0|1"; cmd_set_pref metal_hud "$1" ;;
  set-skip-launcher) shift; (( $# == 1 )) || die "usage: q3-native.zsh set-skip-launcher 0|1"; cmd_set_pref skip_launcher "$1" ;;
  set-debug-logging) shift; (( $# == 1 )) || die "usage: q3-native.zsh set-debug-logging 0|1"; cmd_set_pref debug_logging "$1" ;;
  set-mod)           shift; (( $# == 1 )) || die "usage: q3-native.zsh set-mod <id>"; cmd_set_pref mod "$1" ;;
  launch|run)        shift; cmd_launch "$@" ;;
  collect-logs)      shift; (( $# <= 1 )) || die "usage: q3-native.zsh collect-logs [dest_dir]"; collect_logs "${1:-}" ;;
  daily-check)       shift; daily_check "${1:-}" "${2:-}" ;;
  fixture)           shift; (( $# == 0 )) || die "usage: q3-native.zsh fixture"; cmd_fixture ;;
  jit-test)          shift; (( $# == 0 )) || die "usage: q3-native.zsh jit-test"; cmd_jit_test ;;
  shot)              shift; (( $# == 0 )) || die "usage: q3-native.zsh shot"; cmd_shot ;;
  feature-check)     shift; (( $# == 0 )) || die "usage: q3-native.zsh feature-check"; cmd_feature_check ;;
  restart-test)      shift; (( $# == 0 )) || die "usage: q3-native.zsh restart-test"; cmd_restart_test ;;
  defaults-check)    shift; (( $# == 0 )) || die "usage: q3-native.zsh defaults-check"; cmd_defaults_check ;;
  status)            shift; (( $# == 0 )) || die "usage: q3-native.zsh status"; cmd_status ;;
  *)                 die "usage: q3-native.zsh verify | fetch | build | build-ded | build-client | bundle [--fast] | bundle-conf | bundle-window <bundle> | source | use depot|steam|folder <dir>|none | import [depot|steam|folder <dir>|missionpack [dir]|<dir>] | check folder <dir> | import-config [dir] | apply-defaults | sync-config | mods | mods-dir | open-mods | mod-catalog | install-mod <cpma|cpma-mappack|osp|defrag> | prefs [get [key] | set key=val ...] | set-fps | set-hud | set-skip-launcher | set-debug-logging | set-mod | launch|run | collect-logs [dest_dir] | fixture | jit-test | shot | feature-check | restart-test | defaults-check | status" ;;
esac
