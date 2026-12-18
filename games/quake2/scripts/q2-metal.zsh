#!/bin/zsh
# Quake II Native Metal (q2-metal): fetch, build, install, audit, play, debug, stop, ab, verify.
# Zero OpenGL, zero glmt, zero Vulkan, zero MoltenVK, zero Wine.
#
#   scripts/q2-metal.zsh fetch             clone/reset Q2PRO at pinned commit, apply patches/q2pro-metal, sync q2mtl/
#   scripts/q2-metal.zsh build             fetch, build static SDL2 (no GL/Vulkan), build Q2PRO (USE_METAL=1), audit, install bundle
#   scripts/q2-metal.zsh install           stage, strip, sign, and audit Q2PROMetal.app bundle
#   scripts/q2-metal.zsh bundle-conf       write Info.plist, launcher.conf, quakeonmac.cfg, and compile applauncher
#   scripts/q2-metal.zsh home              write quakeonmac.cfg and q2pro.menu into Q2M_HOME
#   scripts/q2-metal.zsh audit             verify 0 GL headers (ninja -t deps), 0 GL symbols (nm), 0 GL libs, 0 GL strings, 0 newLibraryWithSource
#   scripts/q2-metal.zsh shadercheck       macOS: run q2mshadercheck on prebuilt q2pro.metallib (8/8 functions, 3-tier PSOs, 384-byte UBO)
#   scripts/q2-metal.zsh smoke             macOS: run standalone q2m_smoke Metal ABI harness (28 scenes)
#   scripts/q2-metal.zsh demo              download pinned id Quake II demo (1998) into work/q2-metal/demo
#   scripts/q2-metal.zsh play [args]       macOS: launch Q2PROMetal.app via Launch Services (Game Mode, fullscreen, 240 fps)
#   scripts/q2-metal.zsh debug [args]      macOS: launch Q2PROMetal.app in debug (stats, Metal HUD, developer 1)
#   scripts/q2-metal.zsh stop              stop a running Q2PROMetal process from this worktree
#   scripts/q2-metal.zsh ab [options]      macOS: 3840x2160 off-screen 5-round interleaved A/B vs untouched glmt Q2PRO.app
#   scripts/q2-metal.zsh shot [menu|<map>] [WxH]  off-screen PNG capture + pixel/metallib/world/PSO/flipread checks
#   scripts/q2-metal.zsh fog-check [map] [WxH]    off-screen baseline vs q2m_test_fog mean luminance shift check
#   scripts/q2-metal.zsh entity-check [map] [WxH] off-screen frozen cl_gun 1 vs 0, gl_shadows 1, gl_showtris 1 checks
#   scripts/q2-metal.zsh feature-check [map]      off-screen 7-pass post-processing, tile gamma, MSAA, 4K screenshot check
#   scripts/q2-metal.zsh restart-test [N]  off-screen Nx vid_restart leak test (default 20: threads=0, alloc drift <= 5%)
#   scripts/q2-metal.zsh timedemo [name]   headless timedemo (default q2demo1) + stats/validation/keylog checks
#   scripts/q2-metal.zsh soak              headless feature soak (showtris, shadows, cel, bloom, warp, fog, gamma) + 20x vid_restart
#   scripts/q2-metal.zsh status            show build/bundle/data/log status (key=value)
#   scripts/q2-metal.zsh logs              tail latest q2-metal logs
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

Q2PRO_URL=https://github.com/q2pro/q2pro
Q2PRO_REV=r3834
Q2PRO_COMMIT=601a8df8433b0c50dbbe37c0716c3793fff140a7
SDL2_VERSION=2.32.10
SDL2_URL=https://github.com/libsdl-org/SDL/releases/download/release-$SDL2_VERSION/SDL2-$SDL2_VERSION.tar.gz
SDL2_SHA256=5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165
OPENAL_VERSION=1.24.3
OPENAL_URL=https://openal-soft.org/openal-releases/openal-soft-$OPENAL_VERSION.tar.bz2
OPENAL_SHA256=cb5e6197a1c0da0edcf2a81024953cc8fa8545c3b9474e48c852af709d587892
Q2DEMO_URL=https://deponie.yamagi.org/quake2/idstuff/q2-314-demo-x86.exe
Q2DEMO_SIZE=39015499
Q2DEMO_SHA256=7ace5a43983f10d6bdc9d9b6e17a1032ba6223118d389bd170df89b945a04a1e
Q2M_STEAM_APPID=2320
Q2M_STEAM_DEPOTID=2321
Q2M_DEPOT_COMMAND="download_depot 2320 2321"
Q2M_DEPOT_DOWNLOAD=3957274288
Q2M_DEPOT_ON_DISK=5627104463
Q2M_PAK0_FULL="${Q2M_PAK0_FULL:-183997730}"
Q2M_PAK0_DEMO="${Q2M_PAK0_DEMO:-49951322}"
Q2M_EXTRAS=(rogue xatrix ctf)

setopt extendedglob
zmodload -F zsh/stat b:zstat 2>/dev/null || true
zmodload zsh/system 2>/dev/null || true

if [[ -n "${Q2M_TEST_DEMO:-}" ]]; then
  Q2DEMO_URL="file://$Q2M_TEST_DEMO"
  Q2DEMO_SIZE=0
  if [[ -n "${Q2M_TEST_DEMO_SHA256:-}" ]]; then
    Q2DEMO_SHA256="$Q2M_TEST_DEMO_SHA256"
    [[ ! -f "$Q2M_TEST_DEMO" ]] || Q2DEMO_SIZE=$(wc -c <"$Q2M_TEST_DEMO" | tr -d ' ')
  elif [[ -f "$Q2M_TEST_DEMO" ]]; then
    Q2DEMO_SHA256=$(sha256_of "$Q2M_TEST_DEMO")
    Q2DEMO_SIZE=$(wc -c <"$Q2M_TEST_DEMO" | tr -d ' ')
  else
    Q2DEMO_SHA256=none
  fi
fi

UNAME_S="$(uname -s)"
[[ "$UNAME_S" == Darwin ]] && LAUNCHER_ARCH="-arch arm64" || LAUNCHER_ARCH=""
Q2M_WORK="${Q2M_WORK:-$WORK/q2-metal}"
Q2M_SRC="${Q2M_SRC:-$Q2M_WORK/src/q2pro}"
Q2M_CACHE_DIR="${Q2M_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/q2-metal}"
Q2M_CACHE_DIR="${Q2M_CACHE_DIR:A}"
Q2M_DOWNLOADS="$Q2M_CACHE_DIR/downloads"
Q2M_SDL="$Q2M_WORK/sdl2"
Q2M_OPENAL="$Q2M_WORK/openal"
Q2M_BUILD="$Q2M_WORK/build/q2pro"
Q2M_DEMO="$Q2M_WORK/demo"
Q2M_STORE="${Q2M_STORE:-$Q2M_WORK/data}"
Q2M_DEPOT_COPY="$Q2M_STORE/depot"
Q2M_STEAM_COPY="$Q2M_STORE/steam"
Q2M_IMPORTED="$Q2M_STORE/imported"
Q2M_CURRENT="$Q2M_STORE/current"
Q2M_SOURCE_CONF="$Q2M_STORE/source.conf"
Q2M_BUSY="$Q2M_STORE/busy"
Q2M_PREFS_CONF="$Q2M_WORK/prefs.conf"
Q2M_CONFIG_CONF="$Q2M_WORK/config.conf"
Q2M_HOME="${Q2M_HOME:-$Q2M_WORK/home}"
Q2M_STEAM_DEPOT_EXPLICIT=0
if (( ${+Q2M_STEAM_DEPOT} )); then
  Q2M_STEAM_DEPOT_EXPLICIT=1
else
  Q2M_STEAM_DEPOT=""
fi
Q2M_STEAM_Q2_DIR_EXPLICIT=0
if (( ${+Q2M_STEAM_Q2_DIR} )); then
  Q2M_STEAM_Q2_DIR_EXPLICIT=1
else
  Q2M_STEAM_Q2_DIR=""
fi
Q2M_OFFSCREEN_HOME="$Q2M_WORK/offscreen"
Q2M_RELEASE=0
if [[ -z "${Q2M_APP_VERSION:-}" && -f "$ROOT/scripts/release/quake2-native.zsh" ]]; then
  Q2M_APP_VERSION=$(sed -n 's/^APP_VERSION=//p' "$ROOT/scripts/release/quake2-native.zsh" | head -1)
fi
Q2M_APP_VERSION="${Q2M_APP_VERSION:-1.0.0}"
if [[ "${Q2M_BUNDLE:-}" == app ]]; then
  Q2M_BUNDLE=shared Q2M_RELEASE=1
  Q2M_BUNDLE_ID="${Q2M_BUNDLE_ID:-cz.jandrly.quake2onmac}"
  Q2M_BUNDLE_NAME="${Q2M_BUNDLE_NAME:-Quake II Native}"
  Q2M_APP="${Q2M_APP:-$Q2M_WORK/dist/$Q2M_BUNDLE_NAME.app}"
  [[ "$Q2M_APP_VERSION" == <->.<->.<-> ]] || { print -r -- "[q2-metal] Q2M_APP_VERSION is not a version (1.0.0): '$Q2M_APP_VERSION'" >&2; exit 1; }
fi
Q2M_APP="${${Q2M_APP:-$Q2M_WORK/Q2PROMetal.app}:A}"
Q2M_BIN="$Q2M_APP/Contents/MacOS"
Q2M_APP_RES="$Q2M_APP/Contents/Resources"
Q2M_BUNDLE_ID="${Q2M_BUNDLE_ID:-cz.jandrly.quakeonmac.q2pro.metal}"
Q2M_BUNDLE_NAME="${Q2M_BUNDLE_NAME:-Q2PROMetal}"
Q2M_SIGN_IDENTITY="${Q2M_SIGN_IDENTITY:--}"
Q2M_ENTITLEMENTS="${Q2M_ENTITLEMENTS:-}"
Q2M_FPS="${Q2M_FPS:-240}"
Q2M_SENS="${Q2M_SENS:-2.60}"
Q2M_YAW="${Q2M_YAW:-0.022}"
Q2M_FOV="${Q2M_FOV:-110}"
Q2M_ZOOM_FOV="${Q2M_ZOOM_FOV:-75}"
Q2M_QL_ZOOMSENS="${Q2M_QL_ZOOMSENS:-1}"
Q2M_ZOOM_SENS="${Q2M_ZOOM_SENS:-}"
Q2M_ZOOM_KEY="${Q2M_ZOOM_KEY-MOUSE2 MOUSE3 MOUSE4 MOUSE5}"
Q2M_MOUSE="${Q2M_MOUSE:-defaults}"
Q2M_WINDOW="${Q2M_WINDOW:-}"
Q2M_JOBS="${Q2M_JOBS:-4}"
Q2M_SIZE="${Q2M_SIZE:-1280x720}"
Q2M_LOG_DIR="${Q2M_LOGS:-${QOM_LOGS:-$LOGS}}"
Q2M_BUILD_LOCK="${Q2M_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"

say() { print -r -- "[q2-metal] $*"; }
die() { print -r -- "[q2-metal] $*" >&2; exit 1; }

run_meson() {
  if [[ -n "${Q2M_MESON:-}" ]]; then
    ${=Q2M_MESON} "$@"
  elif command -v meson >/dev/null 2>&1; then
    meson "$@"
  elif command -v uvx >/dev/null 2>&1; then
    uvx --from meson meson "$@"
  else
    die "meson not found (install meson or set Q2M_MESON)"
  fi
}

with_cache_lock() (
  local lock="$1.lock" stage="" fd
  shift
  mkdir -p "${lock:h}"
  : >>"$lock.guard"
  zsystem flock -t 900 -f fd "$lock.guard" || die "cannot lock $lock"
  rmdir "$lock" 2>/dev/null || true
  mkdir "$lock" || die "cannot create $lock"
  cleanup_stage() { [[ -z "$stage" ]] || rm -rf -- "$stage"; rmdir "$lock" 2>/dev/null || true; }
  trap 'cleanup_stage; exit 1' INT TERM HUP
  trap cleanup_stage EXIT ZERR
  rm -rf -- "$lock".stage.*(N/)
  stage=$(mktemp -d "$lock.stage.XXXXXXXX") || die "cannot stage $lock"
  "$@"
)

fetch_file() {
  local url=$1 file=$2 sum=$3
  [[ ! -f "$file" || "$(sha256_of "$file")" != "$sum" ]] || return 0
  say "downloading ${url:t}"
  if [[ "$url" == file://* ]]; then
    cp "${url#file://}" "$stage/${file:t}.part" || return 1
  else
    curl -fsSL --retry 3 -o "$stage/${file:t}.part" "$url" || return 1
  fi
  if [[ "$(sha256_of "$stage/${file:t}.part")" != "$sum" ]]; then
    say "${file:t}: checksum mismatch (expected $sum)" >&2
    return 2
  fi
  mv -f "$stage/${file:t}.part" "$file"
}

enable_ccache() {
  export CC="${CC:-cc}" OBJC="${OBJC:-cc}"
  if [[ "${Q2M_CCACHE:-1}" != 0 ]] && (( $+commands[ccache] )); then
    export CCACHE_DIR="$Q2M_CACHE_DIR/ccache" CCACHE_MAXSIZE=10G
    export CCACHE_BASEDIR="${Q2M_WORK:A}" CCACHE_NOHASHDIR=true
    export CCACHE_SLOPPINESS=include_file_mtime,include_file_ctime
    export CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_OBJC_COMPILER_LAUNCHER=ccache
    compiler_cache=ccache
  fi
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
  local -a sizes
  local -i sum=0
  local s f
  [[ -d "$1" ]] || { print 0; return 0; }
  if (( $+builtins[zstat] )); then
    zstat -A sizes +size -- "$1"/**/*(.DN) 2>/dev/null || true
    for s in $sizes; do sum+=s; done
  else
    for f in "$1"/**/*(.DN); do sum+=$(file_size "$f"); done
  fi
  print -r -- $sum
}

kv_get() { [[ -f "$1" ]] && sed -n "s/^$2=//p" "$1" | tail -1 || true; }

kv_set() {
  local file=$1 key=$2 val=$3
  mkdir -p "${file:h}"
  { [[ ! -f "$file" ]] || grep -v "^$key=" "$file" || true; [[ -z "$val" ]] || print -r -- "$key=$val"; } >"$file.new.$$"
  mv -f "$file.new.$$" "$file"
}

conf_get() { kv_get "$Q2M_SOURCE_CONF" "$1"; }
conf_set() { kv_set "$Q2M_SOURCE_CONF" "$1" "$2"; }

pak_read_exact() {
  setopt localoptions nomultibyte
  local -i fd=$1 want=$2 got=0 rem=0
  local out="" chunk=""
  while (( got < want )); do
    rem=$((want - got))
    chunk=""
    sysread -i $fd -s $rem chunk || return 1
    (( ${#chunk} > 0 )) || return 1
    out+="$chunk"
    got=${#out}
  done
  REPLY="$out"
  return 0
}

pak_u32le() {
  setopt localoptions nomultibyte
  local bytes=$1
  local -i off=$2 b0 b1 b2 b3
  local c0=${bytes[off]} c1=${bytes[off+1]} c2=${bytes[off+2]} c3=${bytes[off+3]}
  b0=$(( #c0 & 0xff ))
  b1=$(( #c1 & 0xff ))
  b2=$(( #c2 & 0xff ))
  b3=$(( #c3 & 0xff ))
  REPLY=$(( b0 + (b1 << 8) + (b2 << 16) + (b3 << 24) ))
}

pak_complete() {
  setopt localoptions nomultibyte
  local f=${1:-} expected=${2:-}
  [[ -n "$f" && -f "$f" && -r "$f" ]] || return 1
  local -i sz=$(file_size "$f")
  (( sz >= 12 )) || return 1
  if [[ -n "$expected" ]]; then
    (( sz == expected )) || return 1
  fi
  (( $+builtins[sysread] && $+builtins[sysseek] )) || zmodload zsh/system 2>/dev/null || return 1
  local fd hdr="" e1="" e2="" c0=""
  local -i dirofs dirlen fpos flen ok=0
  exec {fd}<"$f" 2>/dev/null || return 1
  if pak_read_exact $fd 12; then
    hdr="$REPLY"
    if [[ "${hdr[1,4]}" == "PACK" ]]; then
      pak_u32le "$hdr" 5; dirofs=$REPLY
      pak_u32le "$hdr" 9; dirlen=$REPLY
      if (( dirofs >= 12 && dirofs < 2147483648 && dirlen > 0 && dirlen < 2147483648 && (dirlen % 64) == 0 && dirofs + dirlen <= sz )); then
        if sysseek -u $fd $dirofs 2>/dev/null && pak_read_exact $fd 64; then
          e1="$REPLY"
          c0=${e1[1]}
          pak_u32le "$e1" 57; fpos=$REPLY
          pak_u32le "$e1" 61; flen=$REPLY
          if (( (#c0 & 0xff) != 0 && fpos < 2147483648 && flen < 2147483648 && fpos + flen <= dirofs )); then
            if (( dirlen == 64 )); then
              ok=1
            elif sysseek -u $fd $((dirofs + dirlen - 64)) 2>/dev/null && pak_read_exact $fd 64; then
              e2="$REPLY"
              c0=${e2[1]}
              pak_u32le "$e2" 57; fpos=$REPLY
              pak_u32le "$e2" 61; flen=$REPLY
              if (( (#c0 & 0xff) != 0 && fpos < 2147483648 && flen < 2147483648 && fpos + flen <= dirofs )); then
                ok=1
              fi
            fi
          fi
        fi
      fi
    fi
  fi
  exec {fd}<&-
  (( ok == 1 ))
}

has_data() {
  local d=${1:-} f
  [[ -n "$d" && -d "$d/baseq2" ]] || return 1
  pak_complete "$d/baseq2/pak0.pak" || return 1
  for f in "$d/baseq2"/pak[1-9].pak(N.); do
    pak_complete "$f" || return 1
  done
  return 0
}

kind_of() {
  local d=${1:-}
  [[ -n "$d" && -f "$d/baseq2/pak0.pak" ]] || { print -r -- ""; return 0; }
  case "$(file_size "$d/baseq2/pak0.pak")" in
    $Q2M_PAK0_FULL) print -r -- full ;;
    $Q2M_PAK0_DEMO) print -r -- free ;;
    *)              print -r -- unknown ;;
  esac
}

data_kind_label() {
  case "$(kind_of "$1")" in
    full) print -r -- "the full game" ;;
    free) print -r -- "the demo (maps demo1, demo2, demo3 only)" ;;
    *)    print -r -- "a pak0.pak that is neither the full game's nor the demo's" ;;
  esac
}

data_dir() {
  if [[ -n "${Q2M_DATA:-}" ]]; then
    has_data "$Q2M_DATA" && print -r -- "$Q2M_DATA"
    return 0
  fi
  if has_data "$Q2M_CURRENT"; then
    print -r -- "$Q2M_CURRENT"
    return 0
  fi
  if [[ "${Q2M_BUNDLE:-checkout}" == checkout && "${QOM_SHARED:-0}" != 1 ]]; then
    if has_data "$Q2M_STORE"; then
      print -r -- "$Q2M_STORE"
      return 0
    fi
    if has_data "$Q2M_DEMO"; then
      print -r -- "$Q2M_DEMO"
      return 0
    fi
    if has_data "$WORK/q2/data/current"; then
      print -r -- "$WORK/q2/data/current"
      return 0
    fi
  fi
  return 0
}

need_data() {
  DATA="$(data_dir)"
  [[ -n "$DATA" ]] || die "no Quake II data found: run scripts/q2-metal.zsh use depot | use steam | use folder <dir> | use free (or set Q2M_DATA)"
}

need_built() {
  [[ -x "$Q2M_BUILD/q2pro" ]] || die "q2pro not built: run scripts/q2-metal.zsh build"
}

check_metal_toolchain() {
  [[ "$UNAME_S" == Darwin ]] || return 0
  if ! xcrun -sdk macosx -f metal >/dev/null 2>&1; then
    die "Metal shader compiler missing (xcrun -sdk macosx -f metal failed). Install it with: xcodebuild -downloadComponent MetalToolchain"
  fi
  if ! xcrun -sdk macosx -f metallib >/dev/null 2>&1; then
    die "Metal library linker missing (xcrun -sdk macosx -f metallib failed). Install it with: xcodebuild -downloadComponent MetalToolchain"
  fi
}

prefix_map_flags() {
  PFX_FLAGS=()
  local raw p
  local -A seen=()
  for raw in "${HOME:-}" "${RUNNER_TEMP:-}" "${GITHUB_WORKSPACE:-}" "$ROOT" "$SHARED" "$Q2M_WORK" "$Q2M_SRC"; do
    [[ -n "$raw" ]] || continue
    p="${raw:A}"
    [[ -n "$p" && "$p" != "/" ]] || continue
    if [[ -z "${seen[$p]:-}" ]]; then
      seen[$p]=1
      PFX_FLAGS+=("-ffile-prefix-map=${p}/=")
    fi
  done
}

prepare_mirror() {
  if [[ ! -d "$mirror" ]]; then
    git clone --quiet --bare "$Q2PRO_URL" "$stage/repo" || die "git clone failed: $Q2PRO_URL"
    mv "$stage/repo" "$mirror"
  fi
  git -C "$mirror" cat-file -e "$Q2PRO_COMMIT^{commit}" 2>/dev/null ||
    git -C "$mirror" fetch --quiet origin "$Q2PRO_COMMIT"
}

fetch_q2pro() {
  local src_abs="${Q2M_SRC:A}" work_abs="${Q2M_WORK:A}"
  if [[ "$src_abs" != "$work_abs/"* && "${Q2M_ALLOW_EXTERNAL_SRC:-0}" != 1 ]]; then
    die "refusing to reset/clean Q2M_SRC outside Q2M_WORK ($src_abs not under $work_abs); set Q2M_ALLOW_EXTERNAL_SRC=1 to override"
  fi
  local mirror="$Q2M_CACHE_DIR/mirrors/q2pro.git"
  local stamp="$Q2M_SRC/src/refresh/metal/.q2m-overlay-stamp"
  mkdir -p "${Q2M_SRC:h}"
  if [[ ! -d "$Q2M_SRC/.git" && -n "$(ls -A "$Q2M_SRC" 2>/dev/null || true)" ]]; then
    die "refusing to overwrite Q2M_SRC without Git metadata: $Q2M_SRC"
  fi
  with_cache_lock "$mirror" prepare_mirror
  if [[ ! -d "$Q2M_SRC/.git" ]]; then
    git clone --quiet --no-hardlinks --no-checkout --reference-if-able "$mirror" "$mirror" "$Q2M_SRC"
  fi
  git -C "$Q2M_SRC" cat-file -e "$Q2PRO_COMMIT^{commit}" 2>/dev/null ||
    git -C "$Q2M_SRC" fetch --quiet "$mirror" "$Q2PRO_COMMIT"

  local tree
  tree=$(
    export GIT_INDEX_FILE="$src_abs/.git/q2m-index"
    git -C "$Q2M_SRC" read-tree --reset "$Q2PRO_COMMIT" || exit 1
    git -C "$Q2M_SRC" apply --cached "$ROOT"/patches/q2pro-metal/*.patch || exit 1
    git -C "$Q2M_SRC" write-tree
  )
  git -C "$Q2M_SRC" update-ref --no-deref HEAD "$Q2PRO_COMMIT"
  git -C "$Q2M_SRC" read-tree --reset -u "$tree"
  git -C "$Q2M_SRC" clean --quiet -fd -e subprojects -e src/refresh/metal
  mkdir -p "$Q2M_SRC/src/refresh/metal"
  rsync -rc --delete --exclude='.q2m-overlay-stamp' "$ROOT/q2mtl/" "$Q2M_SRC/src/refresh/metal/"
  {
    print -r -- "commit=$Q2PRO_COMMIT"
    print -r -- "synced=$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  } >"$stamp"
  say "fetched Q2PRO ${Q2PRO_COMMIT[1,8]}, applied patches/q2pro-metal, synced q2mtl/"
}

build_sdl2() {
  local tarball="$Q2M_DOWNLOADS/SDL2-$SDL2_VERSION.tar.gz" key
  key=$({
    print -rl -- "$SDL2_SHA256" "$UNAME_S" "$(uname -m)" "$CC" "$OBJC" "$MACOSX_DEPLOYMENT_TARGET" "${SDKROOT:-}"
    ${=CC} --version
    print -r -- "$functions[compile_sdl2]"
  } | sha256_of -)
  Q2M_SDL="$Q2M_CACHE_DIR/deps/sdl2-$key"
  if [[ ! -s "$Q2M_SDL/lib/libSDL2.a" ]]; then
    with_cache_lock "$tarball" fetch_file "$SDL2_URL" "$tarball" "$SDL2_SHA256"
    with_cache_lock "$Q2M_SDL" compile_sdl2
  fi
  if [[ ! -e "$Q2M_WORK/sdl2" || -L "$Q2M_WORK/sdl2" ]]; then
    ln -sfn "$Q2M_SDL" "$Q2M_WORK/sdl2"
  fi
}

compile_sdl2() {
  [[ ! -s "$Q2M_SDL/lib/libSDL2.a" ]] || return 0
  mkdir -p "$Q2M_LOG_DIR"
  tar -xzf "$tarball" -C "$stage"
  local pfx_str="-ffile-prefix-map=$stage/= -fdebug-prefix-map=$stage/="
  local -a cmake_args=(
    -S "$stage/SDL2-$SDL2_VERSION"
    -B "$stage/build"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX="$Q2M_SDL"
    "-DCMAKE_C_FLAGS=$pfx_str"
    "-DCMAKE_OBJC_FLAGS=$pfx_str"
    -DSDL_SHARED=OFF
    -DSDL_STATIC=ON
    -DSDL_TEST=OFF
    -DSDL_OPENGL=OFF
    -DSDL_OPENGLES=OFF
    -DSDL_VULKAN=OFF
  )

  if [[ "$UNAME_S" == Darwin ]]; then
    cmake_args+=(
      -DCMAKE_OSX_ARCHITECTURES=arm64
      -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET"
      -DSDL_METAL=ON
    )
  else
    cmake_args+=(
      -DSDL_METAL=OFF
      -DSDL_X11=OFF
      -DSDL_WAYLAND=OFF
      -DSDL_KMSDRM=OFF
      -DSDL_ALSA=OFF
      -DSDL_PULSEAUDIO=OFF
      -DSDL_PIPEWIRE=OFF
      -DSDL_SNDIO=OFF
      -DSDL_OSS=OFF
      -DSDL_JACK=OFF
    )
  fi

  say "building static SDL2 $SDL2_VERSION (jobs=$Q2M_JOBS)"
  {
    cmake "${cmake_args[@]}" &&
    cmake --build "$stage/build" -j "$Q2M_JOBS" &&
    DESTDIR="$stage/out" cmake --install "$stage/build"
  } >"$Q2M_LOG_DIR/q2-metal-build-sdl2.log" 2>&1 || {
    tail -40 "$Q2M_LOG_DIR/q2-metal-build-sdl2.log" >&2
    die "SDL2 build failed: $Q2M_LOG_DIR/q2-metal-build-sdl2.log"
  }
  [[ -s "$stage/out$Q2M_SDL/lib/libSDL2.a" ]] || die "SDL2 did not install libSDL2.a"
  cp "$stage/SDL2-$SDL2_VERSION/LICENSE.txt" "$stage/out$Q2M_SDL/"
  mv "$stage/out$Q2M_SDL" "$Q2M_SDL"
}

build_openal() {
  local tarball="$Q2M_DOWNLOADS/${OPENAL_URL:t}" key
  local cxx="${CXX:-c++}"
  key=$({
    print -rl -- "$OPENAL_SHA256" "$UNAME_S" "$(uname -m)" "$CC" "$cxx" "$MACOSX_DEPLOYMENT_TARGET" "${SDKROOT:-}"
    ${=CC} --version
    ${=cxx} --version
    print -r -- "$functions[compile_openal]"
  } | sha256_of -)
  Q2M_OPENAL="$Q2M_CACHE_DIR/deps/openal-$key"
  if [[ ! -s "$Q2M_OPENAL/lib/libopenal.1.dylib" ]]; then
    with_cache_lock "$tarball" fetch_file "$OPENAL_URL" "$tarball" "$OPENAL_SHA256"
    with_cache_lock "$Q2M_OPENAL" compile_openal
  fi
  [[ ! -e "$Q2M_WORK/openal" || -L "$Q2M_WORK/openal" ]] || die "cannot link OpenAL cache over $Q2M_WORK/openal"
  ln -sfn "$Q2M_OPENAL" "$Q2M_WORK/openal"
}

compile_openal() {
  [[ ! -s "$Q2M_OPENAL/lib/libopenal.1.dylib" ]] || return 0
  local src="$stage/openal-soft-$OPENAL_VERSION" out="$stage/out$Q2M_OPENAL"
  local log="$Q2M_LOG_DIR/q2-metal-build-openal.log"
  mkdir -p "$Q2M_LOG_DIR"
  tar -xjf "$tarball" -C "$stage"
  say "building OpenAL Soft $OPENAL_VERSION (jobs=$Q2M_JOBS)"
  {
    cmake -S "$src" -B "$stage/build" -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX="$Q2M_OPENAL" -DCMAKE_INSTALL_NAME_DIR=@rpath \
      -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
      "-DCMAKE_CXX_FLAGS=-ffile-prefix-map=$stage/=" -DCMAKE_SHARED_LINKER_FLAGS=-Wl,-dead_strip_dylibs \
      -DALSOFT_BACKEND_COREAUDIO=ON -DALSOFT_REQUIRE_COREAUDIO=ON \
      -DALSOFT_BACKEND_{PORTAUDIO,PULSEAUDIO,JACK,SNDIO,OSS,SOLARIS,SDL2,WAVE,PIPEWIRE,ALSA}=OFF \
      -DALSOFT_RTKIT=OFF -DALSOFT_UTILS=OFF -DALSOFT_EXAMPLES=OFF -DALSOFT_TESTS=OFF \
      -DALSOFT_EMBED_HRTF_DATA=ON -DALSOFT_INSTALL_HRTF_DATA=OFF &&
    cmake --build "$stage/build" -j "$Q2M_JOBS" &&
    DESTDIR="$stage/out" cmake --install "$stage/build"
  } >"$log" 2>&1 || { tail -40 "$log" >&2; die "OpenAL Soft build failed: $log"; }
  [[ -s "$out/lib/libopenal.1.dylib" && -s "$out/lib/pkgconfig/openal.pc" ]] || die "OpenAL Soft install incomplete"
  cp "$src/COPYING" "$out/"
  mv "$out" "$Q2M_OPENAL"
}

download_wraps() {
  [[ ! -d "$wraps" ]] || return 0
  mkdir "$stage/subprojects"
  cp "$Q2M_SRC"/subprojects/{zlib-ng,libpng}.wrap "$stage/subprojects/"
  touch "$stage/meson.build"
  ( cd "$stage" && MESON_PACKAGE_CACHE_DIR="$stage/packages" run_meson subprojects download --num-processes 2 zlib-ng libpng )
  mv "$stage/packages" "$wraps"
}

build_q2pro() {
  local wraps
  wraps="$Q2M_DOWNLOADS/wraps-$(cat "$Q2M_SRC"/subprojects/{zlib-ng,libpng}.wrap | sha256_of -)"
  [[ -d "$wraps" ]] || with_cache_lock "$wraps" download_wraps
  export MESON_PACKAGE_CACHE_DIR="$wraps"
  check_metal_toolchain
  local use_null="${Q2M_NULL:-}"
  if [[ -z "$use_null" ]]; then
    if [[ "$UNAME_S" == Darwin ]]; then
      use_null=0
    else
      use_null=1
    fi
  fi

  local pc="$Q2M_WORK/pkgconfig" curl=disabled curlv openal=disabled
  if [[ "$UNAME_S" == Darwin ]]; then
    build_openal
    openal=enabled
  fi
  mkdir -p "$pc"
  rm -f "$pc/libcurl.pc"
  if [[ "$UNAME_S" == Darwin && "${Q2M_CURL:-system}" == system ]]; then
    curlv=$(/usr/bin/curl-config --version 2>/dev/null | awk '{ print $2 }' || true)
    [[ -n "$curlv" && -f "$(xcrun --show-sdk-path)/usr/include/curl/curl.h" ]] ||
      die "macOS libcurl requires /usr/bin/curl-config and the SDK curl headers"
    print -rl -- "Name: libcurl" "Description: macOS's own libcurl" "Version: $curlv" "Libs: -lcurl" "Cflags:" >"$pc/libcurl.pc"
    curl=enabled
  fi

  local -a meson_opts=(
    --wrap-mode=nodownload
    --buildtype=release
    --force-fallback-for=zlib,libpng
    --prefer-static
    -Dmetal=true
    -Dsdl2=enabled
    -Dx11=disabled
    -Dwayland=disabled
    -Dlibcurl=$curl
    -Dopenal=$openal
    -Davcodec=disabled
    -Dlibjpeg=disabled
    -Dsystem-wide=false
  )
  if [[ "$use_null" == 1 ]]; then
    meson_opts+=(-Dq2m-null=true)
  fi

  prefix_map_flags
  local pfx_str="${PFX_FLAGS[*]} -fdebug-prefix-map=${Q2M_WORK:A}/="
  if [[ -n "$compiler_cache" ]]; then
    export CC="ccache $CC" OBJC="ccache $OBJC"
  fi
  local conf="$Q2PRO_COMMIT|$UNAME_S|null=$use_null|sdl=$Q2M_SDL|openal=$openal:${Q2M_OPENAL:A}|cc=$CC|objc=$OBJC|flags=${CFLAGS:-}:${OBJCFLAGS:-}|curl=$curl|macos=$MACOSX_DEPLOYMENT_TARGET|pfx=$pfx_str"
  [[ "$(cat "$Q2M_BUILD/.q2m-conf" 2>/dev/null || true)" == "$conf" ]] || rm -rf "$Q2M_BUILD"

  mkdir -p "$Q2M_LOG_DIR"
  say "building Q2PRO USE_METAL=1 (null=$use_null, jobs=$Q2M_JOBS)"
  {
    export PKG_CONFIG_LIBDIR="$Q2M_SDL/lib/pkgconfig:$pc"
    [[ "$openal" == disabled ]] || PKG_CONFIG_LIBDIR+=":$Q2M_OPENAL/lib/pkgconfig"
    unset PKG_CONFIG_PATH
    if [[ ! -f "$Q2M_BUILD/build.ninja" ]]; then
      CFLAGS="${CFLAGS:+$CFLAGS }$pfx_str" OBJCFLAGS="${OBJCFLAGS:+$OBJCFLAGS }$pfx_str" \
        run_meson setup "$Q2M_BUILD" "$Q2M_SRC" "${meson_opts[@]}"
    fi
    print -r -- "$conf" >"$Q2M_BUILD/.q2m-conf"
    run_meson compile -C "$Q2M_BUILD" -j "$Q2M_JOBS"
  } >"$Q2M_LOG_DIR/q2-metal-build-q2pro.log" 2>&1 || {
    tail -50 "$Q2M_LOG_DIR/q2-metal-build-q2pro.log" >&2
    die "Q2PRO build failed: $Q2M_LOG_DIR/q2-metal-build-q2pro.log"
  }

  mkdir -p "$Q2M_BUILD/baseq2"
  local gl
  for gl in "$Q2M_BUILD"/game*.(so|dylib)(N); do
    cp -f "$gl" "$Q2M_BUILD/baseq2/${gl:t}"
  done
  [[ -x "$Q2M_BUILD/q2pro" ]] || die "q2pro binary missing after build"
  if [[ "$UNAME_S" == Darwin ]]; then
    local metallib="$Q2M_BUILD/src/refresh/metal/shaders/q2pro.metallib"
    [[ -f "$metallib" ]] || die "q2pro.metallib missing after Darwin build: $metallib"
    cp -f "$metallib" "$Q2M_BUILD/q2pro.metallib"
    [[ -x "$Q2M_BUILD/src/refresh/metal/tools/q2m_smoke" ]] || die "q2m_smoke missing after Darwin build"
  fi
}

audit_openal() (
  source "$ROOT/scripts/release/quake2-native.zsh"
  check_openal "$1" || die "OpenAL Soft audit failed"
)

audit_build() {
  need_built
  [[ -f "$Q2M_BUILD/build.ninja" ]] || die "missing $Q2M_BUILD/build.ninja"

  local gl_headers=0 gl_symbols=0 gl_libs=0 gl_strings=0
  local hits

  hits=$(ninja -C "$Q2M_BUILD" -t deps | grep -E 'GL/|SDL_opengl|glext|glcorearb|OpenGL\.framework|/glmt|vulkan|MoltenVK' || true)
  if [[ -n "$hits" ]]; then
    gl_headers=$(print -r -- "$hits" | wc -l | tr -d ' ')
    print -r -- "FAIL: GL/Vulkan/glmt headers in ninja -t deps:" >&2
    print -r -- "$hits" | head -20 >&2
  fi

  local -a obj_files=("$Q2M_BUILD"/q2pro.p/*.o(N) "$Q2M_BUILD"/libq2mtl.a.p/*.o(N))
  local sym_bin sym_ext
  if [[ "$UNAME_S" == Darwin ]]; then
    sym_bin=$(nm -m "$Q2M_BUILD/q2pro" | awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^_/) { print $i; break } }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|glmt|vk[A-Z])' || true)
    sym_ext=$({
      nm -u "$Q2M_BUILD/q2pro" 2>/dev/null || true
      (( $#obj_files == 0 )) || nm "${obj_files[@]}" 2>/dev/null || true
    } | awk 'NF >= 1 && $NF !~ /:$/ { sym = $NF; sub(/@.*/, "", sym); print sym }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|SDL_GL_|glmt|vk[A-Z])' || true)
  else
    sym_bin=$(nm "$Q2M_BUILD/q2pro" 2>/dev/null | awk 'NF >= 2 && $NF !~ /:$/ { sym = $NF; sub(/@.*/, "", sym); print sym }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|glmt|vk[A-Z])' || true)
    sym_ext=$({
      nm -D --defined-only "$Q2M_BUILD/q2pro" 2>/dev/null || true
      nm -u "$Q2M_BUILD/q2pro" 2>/dev/null || true
      (( $#obj_files == 0 )) || nm "${obj_files[@]}" 2>/dev/null || true
    } | awk 'NF >= 2 && $NF !~ /:$/ { sym = $NF; sub(/@.*/, "", sym); print sym }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|SDL_GL_|glmt|vk[A-Z])' || true)
  fi
  hits=$(print -rl -- ${sym_bin:+$sym_bin} ${sym_ext:+$sym_ext} | awk 'NF' | sort -u || true)
  if [[ -n "$hits" ]]; then
    gl_symbols=$(print -r -- "$hits" | wc -l | tr -d ' ')
    print -r -- "FAIL: GL/Vulkan/glmt symbols in q2pro:" >&2
    print -r -- "$hits" | head -20 >&2
  fi

  if [[ "$UNAME_S" == Darwin ]]; then
    local audio="$Q2M_OPENAL/lib/libopenal.1.dylib"
    audit_openal "${audio:A}"
    local forbidden='OpenGL|libGL|libEGL|libvulkan|MoltenVK|glmt|SDL2|/opt/homebrew|/usr/local'
    hits=$(otool -L "$Q2M_BUILD/q2pro" | tail -n +2 | grep -E "$forbidden" || true)
    if [[ -x "$Q2M_BUILD/src/refresh/metal/tools/q2m_smoke" ]]; then
      local smoke_libs
      smoke_libs=$(otool -L "$Q2M_BUILD/src/refresh/metal/tools/q2m_smoke" | tail -n +2 | grep -E "$forbidden" || true)
      [[ -z "$smoke_libs" ]] || hits="${hits:+$hits$'\n'}$smoke_libs"
    fi
  else
    hits=$(ldd "$Q2M_BUILD/q2pro" | grep -E 'OpenGL|libGL|libEGL|libvulkan|MoltenVK|glmt' || true)
  fi
  if [[ -n "$hits" ]]; then
    gl_libs=$(print -r -- "$hits" | wc -l | tr -d ' ')
    print -r -- "FAIL: GL/Vulkan/glmt shared libraries linked:" >&2
    print -r -- "$hits" >&2
  fi

  hits=$(strings "$Q2M_BUILD/q2pro" | grep -E '\b(GL_VERSION|glBindTexture|newLibraryWithSource)\b' || true)
  if [[ "$UNAME_S" == Darwin && -x "$Q2M_BUILD/src/refresh/metal/tools/q2m_smoke" ]]; then
    local smoke_strings
    smoke_strings=$(strings "$Q2M_BUILD/src/refresh/metal/tools/q2m_smoke" | grep -E '\b(GL_VERSION|glBindTexture|newLibraryWithSource)\b' || true)
    [[ -z "$smoke_strings" ]] || hits="${hits:+$hits$'\n'}$smoke_strings"
  fi
  if [[ -n "$hits" ]]; then
    gl_strings=$(print -r -- "$hits" | wc -l | tr -d ' ')
    print -r -- "FAIL: forbidden GL/runtime-shader strings in q2pro:" >&2
    print -r -- "$hits" | head -20 >&2
  fi

  print -r -- "audit: $gl_headers GL headers, $gl_symbols GL symbols, $gl_libs GL libraries"
  (( gl_headers == 0 && gl_symbols == 0 && gl_libs == 0 && gl_strings == 0 )) || exit 1
}

run_shadercheck() {
  [[ "$UNAME_S" == Darwin ]] || die "shadercheck requires macOS with Metal"
  check_metal_toolchain
  local tool="$Q2M_BUILD/src/refresh/metal/tools/q2mshadercheck"
  local metallib="$Q2M_BUILD/q2pro.metallib"
  [[ -f "$metallib" ]] || metallib="$Q2M_BUILD/src/refresh/metal/shaders/q2pro.metallib"
  [[ -x "$tool" ]] || die "q2mshadercheck not built ($tool); run scripts/q2-metal.zsh build"
  [[ -f "$metallib" ]] || die "q2pro.metallib not built ($metallib); run scripts/q2-metal.zsh build"
  "$tool" "$metallib"
}

run_smoke() {
  [[ "$UNAME_S" == Darwin ]] || die "smoke requires macOS with Metal"
  local tool="$Q2M_BUILD/src/refresh/metal/tools/q2m_smoke"
  local metallib="$Q2M_BUILD/q2pro.metallib"
  [[ -f "$metallib" ]] || metallib="$Q2M_BUILD/src/refresh/metal/shaders/q2pro.metallib"
  [[ -x "$tool" ]] || die "q2m_smoke not built ($tool); run scripts/q2-metal.zsh build"
  local out rc=0
  if [[ -f "$metallib" ]]; then
    out=$("$tool" "$metallib") || rc=$?
  else
    out=$("$tool") || rc=$?
  fi
  print -r -- "$out"
  (( rc == 0 )) || die "q2m_smoke exited with rc=$rc"
  local summary
  summary=$(print -r -- "$out" | grep -E '^q2m_smoke: [0-9]+/[0-9]+$' | tail -1 || true)
  [[ -n "$summary" ]] || die "q2m_smoke missing summary line"
  local counts="${summary#q2m_smoke: }"
  local passed="${counts%/*}"
  local total="${counts#*/}"
  (( total > 0 && passed == total )) || die "q2m_smoke failed: $summary"
}

restore_swap() {
  if [[ ! -e "$1" && ! -L "$1" && -d "$1.old" && ! -L "$1.old" ]]; then
    mv "$1.old" "$1" || die "could not restore $1.old"
  fi
}

fetch_demo() {
  restore_swap "$Q2M_DEMO"
  local exe="$Q2M_DOWNLOADS/q2-314-demo-x86.exe"
  conf_set free_error ""
  if has_data "$Q2M_DEMO"; then
    say "demo data already in $Q2M_DEMO"
    return 0
  fi
  local result=0
  with_cache_lock "$exe" fetch_file "$Q2DEMO_URL" "$exe" "$Q2DEMO_SHA256" || result=$?
  if (( result )); then
    if (( result == 2 )); then
      conf_set free_error "The download is not the demo expected. Nothing of it is used."
    else
      conf_set free_error "The download stopped. Check the network connection."
    fi
    return 1
  fi
  rm -rf "$Q2M_DEMO.new"
  mkdir -p "$Q2M_DEMO.new"
  local rc=0
  unzip -q -o "$exe" 'Install/Data/baseq2/pak0.pak' 'Install/Data/baseq2/players/*' 'Install/Data/DOCS/license.txt' -d "$Q2M_DEMO.new" >/dev/null 2>&1 || rc=$?
  if (( rc != 0 && rc != 1 )) || ! pak_complete "$Q2M_DEMO.new/Install/Data/baseq2/pak0.pak"; then
    rm -rf "$Q2M_DEMO.new"
    conf_set free_error "The demo's archive does not unpack."
    say "demo archive failed to unpack valid baseq2/pak0.pak (rc=$rc)" >&2
    return 1
  fi
  rm -rf "$Q2M_DEMO.old"
  if [[ -e "$Q2M_DEMO" ]]; then
    if ! mv "$Q2M_DEMO" "$Q2M_DEMO.old"; then
      rm -rf "$Q2M_DEMO.new"
      conf_set free_error "The demo's archive does not unpack."
      say "could not rotate $Q2M_DEMO" >&2
      return 1
    fi
  fi
  mkdir -p "$Q2M_DEMO"
  if ! mv "$Q2M_DEMO.new/Install/Data/baseq2" "$Q2M_DEMO/baseq2"; then
    rm -rf "$Q2M_DEMO" "$Q2M_DEMO.new"
    [[ ! -e "$Q2M_DEMO.old" ]] || mv "$Q2M_DEMO.old" "$Q2M_DEMO" 2>/dev/null || true
    conf_set free_error "The demo's archive does not unpack."
    say "could not install demo baseq2 into $Q2M_DEMO" >&2
    return 1
  fi
  [[ ! -f "$Q2M_DEMO.new/Install/Data/DOCS/license.txt" ]] || mv "$Q2M_DEMO.new/Install/Data/DOCS/license.txt" "$Q2M_DEMO/license.txt"
  rm -rf "$Q2M_DEMO.new" "$Q2M_DEMO.old"
  say "demo data unpacked into $Q2M_DEMO"
}

run_offscreen() {
  local limit=$1 logfile=$2 keylog=$3; shift 3
  mkdir -p "$Q2M_OFFSCREEN_HOME/baseq2" "$Q2M_LOG_DIR"
  rm -f "$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log" "$logfile"
  [[ -z "$keylog" ]] || rm -f "$keylog"
  sync_hud "$ROOT/assets/q2-hud" "$Q2M_OFFSCREEN_HOME/baseq2/pics"
  cp -f "$Q2M_SRC/src/client/ui/q2pro.menu" "$Q2M_OFFSCREEN_HOME/baseq2/q2pro.menu" 2>/dev/null || true

  local -a env_args=(
    "SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-dummy}"
    "SDL_AUDIODRIVER=${SDL_AUDIODRIVER:-dummy}"
    "Q2M_OFFSCREEN=1"
    "Q2M_STATS=${Q2M_STATS:-200}"
  )
  [[ -z "$keylog" ]] || env_args+=("Q2M_KEYLOG=$keylog")
  [[ -z "${Q2M_FLIP_TRACE:-}" ]] || env_args+=("Q2M_FLIP_TRACE=$Q2M_FLIP_TRACE")
  [[ -z "${Q2M_PRESENT:-}" ]] || env_args+=("Q2M_PRESENT=$Q2M_PRESENT")
  [[ -z "${Q2M_METALLIB:-}" ]] || env_args+=("Q2M_METALLIB=$Q2M_METALLIB")
  [[ -z "${Q2M_MEMORYLESS_DEPTH:-}" ]] || env_args+=("Q2M_MEMORYLESS_DEPTH=$Q2M_MEMORYLESS_DEPTH")
  [[ -z "${Q2M_INPLACE_GAMMA:-}" ]] || env_args+=("Q2M_INPLACE_GAMMA=$Q2M_INPLACE_GAMMA")
  [[ -z "${Q2M_BINARY_ARCHIVE:-}" ]] || env_args+=("Q2M_BINARY_ARCHIVE=$Q2M_BINARY_ARCHIVE")

  (
    cd "$Q2M_OFFSCREEN_HOME"
    exec env "${env_args[@]}" "$Q2M_BUILD/q2pro" \
      +set basedir "$DATA" \
      +set libdir "$Q2M_BUILD" \
      +set homedir "$Q2M_OFFSCREEN_HOME" \
      +set logfile 1 +set logfile_flush 1 +set logfile_name console \
      +set vid_fullscreen 0 +set vid_geometry "$Q2M_SIZE" \
      +set gl_bilerp_chars 1 +set gl_fontshadow 1 \
      +set gl_swapinterval 0 +set r_maxfps 0 \
      "$@" </dev/null >"$logfile" 2>&1
  ) &
  local pid=$! waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if (( waited++ >= limit * 2 )); then
      kill -9 "$pid" 2>/dev/null || true
      die "q2pro timed out after ${limit}s: $logfile"
    fi
    sleep 0.5
  done
  wait "$pid" || { tail -40 "$logfile" >&2; die "q2pro exited non-zero: $logfile"; }
}

verify_shot_output() {
  python3 -I - "$@" <<'PY'
import re, struct, sys, zlib

mode = sys.argv[1]

def decode_png(path, want_w, want_h, keep_rows=None, sample_grid=False, return_rgb=False):
    raw = open(path, "rb").read()
    if raw[:8] != b"\x89PNG\r\n\x1a\n":
        raise SystemExit(f"invalid PNG signature in {path}")
    pos = 8
    ihdr = None
    idat = bytearray()
    while pos + 8 <= len(raw):
        length, ctype = struct.unpack(">I4s", raw[pos:pos + 8])
        data = raw[pos + 8:pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", data)
        elif ctype == b"IDAT":
            idat.extend(data)
        elif ctype == b"IEND":
            break
    if not ihdr:
        raise SystemExit(f"PNG missing IHDR: {path}")
    w, h, bit_depth, color_type, comp, flt, interlace = ihdr
    if w != want_w or h != want_h:
        raise SystemExit(f"PNG dimensions {w}x{h} != expected {want_w}x{want_h}: {path}")
    if bit_depth != 8 or color_type not in (2, 6) or interlace != 0:
        raise SystemExit(f"unsupported PNG format depth={bit_depth} type={color_type} interlace={interlace}")
    bpp = 3 if color_type == 2 else 4
    stride = w * bpp
    inflated = zlib.decompress(bytes(idat))
    if len(inflated) != h * (1 + stride):
        raise SystemExit(f"unexpected PNG inflated size {len(inflated)} != {h * (1 + stride)}")

    prev = bytearray(stride)
    step = 2 if w <= 1920 else 4
    mv = memoryview(inflated)
    offset = 0
    rows_out = []
    rgb_out = bytearray(w * h * 3) if return_rgb else None
    samples = []
    sample_ys = []
    non_black = 0
    total_sampled = 0
    luma_sum = 0.0
    half_h = h // 2
    top_luma = 0.0
    top_count = 0
    bot_luma = 0.0
    bot_count = 0
    bot_non_black = 0
    unique_colors = set()
    uniq_cap = 256 if mode == "menu" else 1024

    for y in range(h):
        ftype = inflated[offset]
        offset += 1
        row = bytearray(mv[offset:offset + stride])
        offset += stride
        if ftype == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xff
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xff
        elif ftype == 3:
            for i in range(bpp):
                row[i] = (row[i] + (prev[i] >> 1)) & 0xff
            for i in range(bpp, stride):
                row[i] = (row[i] + ((row[i - bpp] + prev[i]) >> 1)) & 0xff
        elif ftype == 4:
            for i in range(bpp):
                row[i] = (row[i] + prev[i]) & 0xff
            for i in range(bpp, stride):
                a = row[i - bpp]
                b = prev[i]
                c = prev[i - bpp]
                p = a + b - c
                pa = p - a if p >= a else a - p
                pb = p - b if p >= b else b - p
                pc = p - c if p >= c else c - p
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xff
        elif ftype != 0:
            raise SystemExit(f"unknown PNG filter type {ftype}")

        if keep_rows is not None and y in keep_rows:
            rows_out.append((y, bytes(row)))

        if return_rgb:
            dst_off = y * w * 3
            if bpp == 3:
                rgb_out[dst_off:dst_off + w * 3] = row
            else:
                rgb_out[dst_off:dst_off + w * 3:3] = row[0::4]
                rgb_out[dst_off + 1:dst_off + w * 3:3] = row[1::4]
                rgb_out[dst_off + 2:dst_off + w * 3:3] = row[2::4]

        if sample_grid and (y % step) == 0:
            is_top = y < half_h
            for x in range(0, w, step):
                px = x * bpp
                r, g, b = row[px], row[px + 1], row[px + 2]
                total_sampled += 1
                luma = 0.299 * r + 0.587 * g + 0.114 * b
                luma_sum += luma
                if is_top:
                    top_luma += luma
                    top_count += 1
                else:
                    bot_luma += luma
                    bot_count += 1
                if r > 8 or g > 8 or b > 8:
                    non_black += 1
                    if not is_top:
                        bot_non_black += 1
                if len(unique_colors) < uniq_cap:
                    unique_colors.add((r >> 2, g >> 2, b >> 2))
                if mode in ("fog", "entity", "feature"):
                    samples.append((r, g, b))
                    if mode == "entity":
                        sample_ys.append(y)
        prev = row

    return {
        "w": w, "h": h, "bpp": bpp, "rows": rows_out, "rgb": rgb_out,
        "samples": samples, "sample_ys": sample_ys,
        "non_black_pct": (100.0 * non_black / total_sampled) if total_sampled else 0.0,
        "mean_luma": (luma_sum / total_sampled) if total_sampled else 0.0,
        "top_mean": (top_luma / top_count) if top_count else 0.0,
        "bot_mean": (bot_luma / bot_count) if bot_count else 0.0,
        "bot_non_black": bot_non_black,
        "unique_colors": len(unique_colors),
    }

def decode_tga_rgb(path, want_w, want_h):
    raw = open(path, "rb").read()
    if len(raw) < 18:
        raise SystemExit(f"TGA too short: {path}")
    id_len, cmap_type, img_type = raw[0], raw[1], raw[2]
    w, h = struct.unpack_from("<HH", raw, 12)
    bpp, desc = raw[16], raw[17]
    if img_type != 2 or cmap_type != 0 or bpp != 24:
        raise SystemExit(f"unsupported TGA format type={img_type} cmap={cmap_type} bpp={bpp}: {path}")
    if w != want_w or h != want_h:
        raise SystemExit(f"TGA dimensions {w}x{h} != expected {want_w}x{want_h}: {path}")
    row_bytes = w * 3
    start = 18 + id_len
    if len(raw) < start + h * row_bytes:
        raise SystemExit(f"truncated TGA payload: {path}")
    top_origin = (desc & 0x20) != 0
    rgb = bytearray(h * row_bytes)
    mv = memoryview(raw)
    for y in range(h):
        src_y = y if top_origin else (h - 1 - y)
        s = start + src_y * row_bytes
        d = y * row_bytes
        src_row = mv[s:s + row_bytes]
        rgb[d:d + row_bytes:3] = src_row[2::3]
        rgb[d + 1:d + row_bytes:3] = src_row[1::3]
        rgb[d + 2:d + row_bytes:3] = src_row[0::3]
    return rgb

def get_int(line, key, label):
    m = re.search(rf"\b{key}=(\d+)\b", line)
    if not m:
        raise SystemExit(f"{label} missing {key}= in: {line}")
    return int(m.group(1))

def check_common_log(log, label):
    shut_lines = re.findall(r"q2m: shutdown complete[^\n]*", log)
    if not shut_lines:
        raise SystemExit(f"{label} log missing 'q2m: shutdown complete'")
    shut = shut_lines[-1]
    threads = get_int(shut, "threads", label)
    if threads != 0:
        raise SystemExit(f"{label} leaked presenter threads={threads}")
    if "q2m: invalid " in log:
        raise SystemExit(f"{label} log contains 'q2m: invalid '")
    for m in re.finditer(r"\binvalid=(\d+)\b", log):
        if int(m.group(1)) != 0:
            raise SystemExit(f"{label} log has non-zero invalid={m.group(1)}")
    return shut

def check_world_shutdown(shut, log, label):
    world_vbo = get_int(shut, "world_vbo", label)
    lm_pages = get_int(shut, "lightmap_pages", label)
    lm_updates = get_int(shut, "lightmap_updates", label)
    uau = get_int(shut, "upload_after_use", label)
    uau_lm = get_int(shut, "upload_after_use_lm", label)
    uau_other = get_int(shut, "upload_after_use_other", label)
    shadow_draws = get_int(shut, "shadow_draws", label)
    if world_vbo != 1:
        raise SystemExit(f"{label} expected world_vbo=1, got {world_vbo}")
    if lm_pages <= 0:
        raise SystemExit(f"{label} expected lightmap_pages > 0, got {lm_pages}")
    if uau_other != 0:
        raise SystemExit(f"{label} expected upload_after_use_other=0, got {uau_other}")
    if not re.search(r"q2m: pso tier=(fog|all)\b", log):
        raise SystemExit(f"{label} log missing 'q2m: pso tier=fog|all' from R_EndRegistration")
    return world_vbo, lm_pages, lm_updates, uau, uau_lm, uau_other, shadow_draws

def check_metal_log(log, has_metallib, label, require_pso=True):
    if has_metallib and "q2m: metallib loaded" not in log:
        raise SystemExit(f"{label} log missing 'q2m: metallib loaded'")
    if require_pso:
        if "q2m: pso core=" not in log:
            raise SystemExit(f"{label} log missing 'q2m: pso core='")
        if "q2m: pso miss " in log:
            raise SystemExit(f"{label} log recorded runtime PSO miss")
        pso_after = [int(m.group(1)) for m in re.finditer(r"\bpso_after_frame1=(\d+)\b", log)]
        if not pso_after or any(v != 0 for v in pso_after):
            raise SystemExit(f"{label} log unexpected pso_after_frame1={pso_after}")
    val_re = re.compile(r"MTLDebug|Metal API Validation|MTLGPUDebug|failed assertion|command buffer error", re.I)
    ignore_re = re.compile(r"API Validation Enabled|Shader Validation Enabled", re.I)
    for line in log.splitlines():
        if val_re.search(line) and not ignore_re.search(line):
            raise SystemExit(f"Metal validation/CB error in log: {line}")

if mode == "bots":
    log_path, *shots = sys.argv[2:]
    log = open(log_path, errors="replace").read()
    shut = check_common_log(log, "bot-check")
    if get_int(shut, "invalid", "bot-check") or get_int(shut, "frames", "bot-check") < 300:
        raise SystemExit("bot-check failed to finish 300 valid frames")
    if "==== ShutdownGame ====" not in log:
        raise SystemExit("bot-check missing game shutdown")
    spawned = re.findall(r"bot (Bot[1-4]) players/(?:male|female|cyborg)/tris\.md2", log)
    moved = re.findall(r"bot (Bot[1-4]) ticks=(\d+) moves=(\d+)", log)
    if len(set(spawned)) != 4 or {name for name, ticks, moves in moved
                                  if int(ticks) >= 250 and int(moves) >= 30} != set(spawned):
        raise SystemExit(f"bot-check failed: spawned={spawned}, movement={moved}")
    if "backend=metal" in log:
        check_metal_log(log, True, "bot-check")
        for shot in shots:
            rgb = decode_png(shot, 640, 480, return_rgb=True)["rgb"]
            green = sum(r < 32 and g > 140 and b < 32 for r, g, b in zip(rgb[0::3], rgb[1::3], rgb[2::3]))
            if green >= 500:
                print(f"bot-check Metal: {green} bright-green pixels in {shot}")
                break
        else:
            raise SystemExit("bot-check found no bright-green player in chase view")
    elif "backend=null" not in log:
        raise SystemExit("bot-check unknown backend")
    print(f"bot-check OK: {moved} invalid=0")
    sys.exit(0)

if mode == "clear":
    png_path, size_str, color_str, log_path, has_metallib_str = sys.argv[2:7]
    want_w, want_h = (int(x) for x in size_str.lower().split("x"))
    has_metallib = int(has_metallib_str) != 0
    log = open(log_path, errors="replace").read()
    check_common_log(log, "shot")
    img = decode_png(png_path, want_w, want_h, keep_rows={0, want_h // 2, want_h - 1})
    if "backend=metal" not in log:
        print(f"shot check OK (null): {want_w}x{want_h} PNG threads=0")
        sys.exit(0)
    check_metal_log(log, has_metallib, "shot", require_pso=False)
    m_hex = re.match(r"^#([0-9a-fA-F]{6})$", color_str)
    if m_hex:
        exp = (int(m_hex.group(1)[0:2], 16), int(m_hex.group(1)[2:4], 16), int(m_hex.group(1)[4:6], 16))
        bpp = img["bpp"]
        for y, rbytes in img["rows"]:
            for x in (0, want_w // 2, want_w - 1):
                px = (rbytes[x * bpp], rbytes[x * bpp + 1], rbytes[x * bpp + 2])
                if any(abs(px[c] - exp[c]) > 1 for c in range(3)):
                    raise SystemExit(f"PNG pixel ({x},{y}) = {px}, expected {exp}")
        print(f"shot check OK: {want_w}x{want_h} PNG clear={exp} metallib_loaded={has_metallib} threads=0")
    else:
        print(f"shot check OK: {want_w}x{want_h} PNG metallib_loaded={has_metallib} threads=0")

elif mode == "menu":
    png_path, size_str, log_path, has_metallib_str = sys.argv[2:6]
    want_w, want_h = (int(x) for x in size_str.lower().split("x"))
    has_metallib = int(has_metallib_str) != 0
    log = open(log_path, errors="replace").read()
    check_common_log(log, "shot menu")
    is_metal = "backend=metal" in log
    img = decode_png(png_path, want_w, want_h, sample_grid=is_metal)
    if not is_metal:
        print(f"shot menu OK (null): {want_w}x{want_h} PNG invalid=0 threads=0")
        sys.exit(0)
    check_metal_log(log, has_metallib, "shot menu")
    if img["non_black_pct"] < 30.0:
        raise SystemExit(
            f"PNG mostly blank/black: non_black={img['non_black_pct']:.2f}% (< 30%), "
            f"top_luma={img['top_mean']:.2f}, bot_luma={img['bot_mean']:.2f}"
        )
    if img["top_mean"] <= img["bot_mean"]:
        raise SystemExit(f"console orientation check failed: top_luma={img['top_mean']:.2f} <= bottom_luma={img['bot_mean']:.2f}")
    if img["bot_non_black"] == 0:
        raise SystemExit("menu bottom half has 0 non-black pixels")
    if img["unique_colors"] < 16:
        raise SystemExit(f"menu graphics/text check failed: unique_colors={img['unique_colors']} (< 16)")
    print(f"shot menu OK: {want_w}x{want_h} non_black={img['non_black_pct']:.1f}% top_luma={img['top_mean']:.1f} "
          f"bottom_luma={img['bot_mean']:.1f} unique_colors={img['unique_colors']} pso_after_frame1=0 invalid=0 threads=0")

elif mode == "map":
    png_path, size_str, log_path, has_metallib_str, map_name = sys.argv[2:7]
    want_w, want_h = (int(x) for x in size_str.lower().split("x"))
    has_metallib = int(has_metallib_str) != 0
    label = f"shot {map_name}"
    log = open(log_path, errors="replace").read()
    shut = check_common_log(log, label)
    world_vbo, lm_pages, lm_updates, uau, uau_lm, uau_other, _ = check_world_shutdown(shut, log, label)
    is_metal = "backend=metal" in log
    img = decode_png(png_path, want_w, want_h, sample_grid=is_metal)
    if not is_metal:
        print(f"shot {map_name} OK (null): {want_w}x{want_h} PNG world_vbo={world_vbo} lightmap_pages={lm_pages} "
              f"lightmap_updates={lm_updates} upload_after_use={uau} upload_after_use_lm={uau_lm} "
              f"upload_after_use_other={uau_other} invalid=0 threads=0")
        sys.exit(0)
    check_metal_log(log, has_metallib, label)
    min_non_black = 35.0 if map_name == "demo2" else 50.0
    if img["non_black_pct"] < min_non_black:
        raise SystemExit(f"PNG mostly blank/black: non_black={img['non_black_pct']:.2f}% (< {min_non_black:.0f}%), mean_luma={img['mean_luma']:.2f}")
    if img["unique_colors"] < 64:
        raise SystemExit(f"3D world colour check failed: unique_colors={img['unique_colors']} (< 64)")
    print(f"shot {map_name} OK: {want_w}x{want_h} non_black={img['non_black_pct']:.1f}% mean_luma={img['mean_luma']:.2f} "
          f"unique_colors={img['unique_colors']} world_vbo={world_vbo} lightmap_pages={lm_pages} "
          f"lightmap_updates={lm_updates} upload_after_use={uau} pso_after_frame1=0 invalid=0 threads=0")

elif mode == "fog":
    base_png, fog_png, size_str, log_path, has_metallib_str, map_name, fog_spec = sys.argv[2:9]
    want_w, want_h = (int(x) for x in size_str.lower().split("x"))
    has_metallib = int(has_metallib_str) != 0
    label = f"fog-check {map_name}"
    log = open(log_path, errors="replace").read()
    shut = check_common_log(log, label)
    world_vbo, lm_pages, lm_updates, uau, _, _, _ = check_world_shutdown(shut, log, label)
    is_metal = "backend=metal" in log
    base_img = decode_png(base_png, want_w, want_h, sample_grid=is_metal)
    fog_img = decode_png(fog_png, want_w, want_h, sample_grid=is_metal)
    if not is_metal:
        print(f"fog-check OK (null): map={map_name} {want_w}x{want_h} fog='{fog_spec}' "
              f"world_vbo={world_vbo} lightmap_pages={lm_pages} lightmap_updates={lm_updates} "
              f"upload_after_use={uau} invalid=0 threads=0")
        sys.exit(0)
    check_metal_log(log, has_metallib, label)
    for tag, img in (("baseline", base_img), ("fog", fog_img)):
        if img["non_black_pct"] < 50.0:
            raise SystemExit(f"PNG mostly blank/black ({tag}): non_black={img['non_black_pct']:.2f}% (< 50%), mean_luma={img['mean_luma']:.2f}")
        if img["unique_colors"] < 64:
            raise SystemExit(f"3D world colour check failed ({tag}): unique_colors={img['unique_colors']} (< 64)")
    parts = [float(x) for x in fog_spec.split()]
    if len(parts) < 4:
        raise SystemExit(f"fog-check requires 'density r g b', got: {fog_spec}")
    target_luma = (0.299 * parts[1] + 0.587 * parts[2] + 0.114 * parts[3]) * 255.0
    base_luma, fog_luma = base_img["mean_luma"], fog_img["mean_luma"]
    delta = fog_luma - base_luma
    changed = sum(1 for a, b in zip(base_img["samples"], fog_img["samples"]) if a != b)
    changed_pct = (100.0 * changed / len(base_img["samples"])) if base_img["samples"] else 0.0
    if abs(fog_luma - target_luma) >= abs(base_luma - target_luma) or abs(delta) < 0.05 or changed == 0:
        raise SystemExit(
            f"fog-check FAILED: map={map_name} {want_w}x{want_h} base_luma={base_luma:.3f} "
            f"fog_luma={fog_luma:.3f} target_luma={target_luma:.2f} delta={delta:+.3f} changed={changed_pct:.2f}%"
        )
    print(f"fog-check OK: map={map_name} {want_w}x{want_h} base_luma={base_luma:.3f} "
          f"fog_luma={fog_luma:.3f} target_luma={target_luma:.2f} delta={delta:+.3f} "
          f"changed={changed_pct:.2f}% world_vbo={world_vbo} lightmap_pages={lm_pages} "
          f"pso_after_frame1=0 invalid=0 threads=0")

elif mode == "entity":
    gun1_png, gun0_png, shad_png, tris_png, size_str, log_path, has_metallib_str, map_name = sys.argv[2:10]
    want_w, want_h = (int(x) for x in size_str.lower().split("x"))
    has_metallib = int(has_metallib_str) != 0
    label = f"entity-check {map_name}"
    log = open(log_path, errors="replace").read()
    shut = check_common_log(log, label)
    world_vbo, lm_pages, _, _, _, _, shadow_draws = check_world_shutdown(shut, log, label)
    if shadow_draws <= 0:
        raise SystemExit(f"{label} expected shadow_draws > 0 with gl_shadows 1, got {shadow_draws}")
    is_metal = "backend=metal" in log
    gun1_img = decode_png(gun1_png, want_w, want_h, sample_grid=is_metal)
    gun0_img = decode_png(gun0_png, want_w, want_h, sample_grid=is_metal)
    shad_img = decode_png(shad_png, want_w, want_h, sample_grid=is_metal)
    tris_img = decode_png(tris_png, want_w, want_h, sample_grid=is_metal)
    if not is_metal:
        print(f"entity-check OK (null): map={map_name} {want_w}x{want_h} shadow_draws={shadow_draws} "
              f"world_vbo={world_vbo} lightmap_pages={lm_pages} invalid=0 threads=0")
        sys.exit(0)
    check_metal_log(log, has_metallib, label)
    for tag, img in (("gun1", gun1_img), ("gun0", gun0_img), ("shadows", shad_img), ("showtris", tris_img)):
        if img["non_black_pct"] < 50.0:
            raise SystemExit(f"PNG mostly blank/black ({tag}): non_black={img['non_black_pct']:.2f}% (< 50%), mean_luma={img['mean_luma']:.2f}")
        if img["unique_colors"] < 64:
            raise SystemExit(f"3D entity colour check failed ({tag}): unique_colors={img['unique_colors']} (< 64)")

    top_cut = want_h // 3
    bot_cut = (want_h * 2) // 3
    bot_total = 0
    bot_changed = 0
    bot_weapon_px = 0
    top_total = 0
    top_changed = 0
    for y, a, b in zip(gun1_img["sample_ys"], gun1_img["samples"], gun0_img["samples"]):
        diff = abs(a[0] - b[0]) + abs(a[1] - b[1]) + abs(a[2] - b[2])
        if y >= bot_cut:
            bot_total += 1
            if diff > 12:
                bot_changed += 1
                if a[0] > 8 or a[1] > 8 or a[2] > 8:
                    bot_weapon_px += 1
        elif y < top_cut:
            top_total += 1
            if diff > 12:
                top_changed += 1

    bot_changed_pct = (100.0 * bot_changed / bot_total) if bot_total else 0.0
    top_changed_pct = (100.0 * top_changed / top_total) if top_total else 0.0
    if bot_changed_pct < 1.0 or bot_weapon_px == 0 or bot_changed_pct <= top_changed_pct:
        raise SystemExit(
            f"entity-check weapon visibility FAILED: bot_changed={bot_changed_pct:.2f}% "
            f"top_changed={top_changed_pct:.2f}% bot_weapon_px={bot_weapon_px}"
        )

    tris_bright = 0
    for a, t in zip(gun1_img["samples"], tris_img["samples"]):
        la = 0.299 * a[0] + 0.587 * a[1] + 0.114 * a[2]
        lt = 0.299 * t[0] + 0.587 * t[1] + 0.114 * t[2]
        if lt > la + 20.0:
            tris_bright += 1
    tris_pct = (100.0 * tris_bright / len(gun1_img["samples"])) if gun1_img["samples"] else 0.0
    if tris_pct < 0.5:
        raise SystemExit(f"entity-check showtris FAILED: bright_wireframe={tris_pct:.2f}% (< 0.5%)")

    print(f"entity-check OK: map={map_name} {want_w}x{want_h} gun_bot_changed={bot_changed_pct:.2f}% "
          f"gun_top_changed={top_changed_pct:.2f}% gun_weapon_px={bot_weapon_px} "
          f"shadow_draws={shadow_draws} showtris_bright={tris_pct:.2f}% "
          f"pso_after_frame1=0 invalid=0 threads=0")

elif mode == "feature":
    work_dir, map_name, has_metallib_str = sys.argv[2:5]
    has_metallib = int(has_metallib_str) != 0
    passes = {}
    is_metal = None
    for idx in range(1, 8):
        log_path = f"{work_dir}/pass{idx}-combined.log"
        label = f"feature-check pass{idx}"
        log = open(log_path, errors="replace").read()
        shut = check_common_log(log, label)
        check_world_shutdown(shut, log, label)
        metal_here = "backend=metal" in log
        if is_metal is None:
            is_metal = metal_here
        elif is_metal != metal_here:
            raise SystemExit(f"{label} backend mismatch")
        if is_metal:
            check_metal_log(log, has_metallib, label)
        passes[idx] = {
            "log": log,
            "shut": shut,
            "tile_gamma": get_int(shut, "tile_gamma", label),
            "bypass": get_int(shut, "bypass", label),
            "gamma_fallback": get_int(shut, "gamma_fallback", label),
            "bloom_passes": get_int(shut, "bloom_passes", label),
            "warp_frames": get_int(shut, "warp_frames", label),
            "last_render_encoders": get_int(shut, "last_render_encoders", label),
            "samples": get_int(shut, "samples", label),
        }

    p1, p2, p3, p4, p5, p6, p7 = (passes[i] for i in range(1, 8))

    if p1["tile_gamma"] != 0 or p1["bypass"] <= 0 or p1["gamma_fallback"] != 0:
        raise SystemExit(f"feature-check pass1 (neutral) failed: {p1['shut']}")
    if p2["tile_gamma"] <= 0 or p2["gamma_fallback"] != 0:
        raise SystemExit(f"feature-check pass2 (tile gamma) failed: {p2['shut']}")
    if p2["last_render_encoders"] != p1["last_render_encoders"]:
        raise SystemExit(
            f"feature-check pass2 encoder count {p2['last_render_encoders']} != pass1 {p1['last_render_encoders']}"
        )
    if p3["tile_gamma"] != 0 or p3["gamma_fallback"] <= 0:
        raise SystemExit(f"feature-check pass3 (fallback gamma) failed: {p3['shut']}")
    if p3["last_render_encoders"] != p2["last_render_encoders"] + 1:
        raise SystemExit(
            f"feature-check pass3 encoder count {p3['last_render_encoders']} != pass2 + 1 ({p2['last_render_encoders'] + 1})"
        )
    if p4["bloom_passes"] != 4:
        raise SystemExit(f"feature-check pass4 expected bloom_passes=4 (2 + 2*1), got {p4['bloom_passes']}")
    if p5["warp_frames"] <= 0:
        raise SystemExit(f"feature-check pass5 expected warp_frames > 0, got {p5['warp_frames']}")
    if p6["samples"] != 4:
        raise SystemExit(f"feature-check pass6 expected samples=4, got {p6['samples']}")
    if p6["tile_gamma"] != 0 or p6["gamma_fallback"] <= 0:
        raise SystemExit(f"feature-check pass6 (MSAA 4x fallback gamma) failed: {p6['shut']}")

    img1 = decode_png(f"{work_dir}/pass1/baseq2/screenshots/p1_neutral.png", 1280, 720, sample_grid=is_metal)
    img2 = decode_png(f"{work_dir}/pass2/baseq2/screenshots/p2_gamma.png", 1280, 720, sample_grid=is_metal)
    img3 = decode_png(f"{work_dir}/pass3/baseq2/screenshots/p3_fallback.png", 1280, 720, sample_grid=is_metal)
    img4 = decode_png(f"{work_dir}/pass4/baseq2/screenshots/p4_bloom.png", 1280, 720, sample_grid=is_metal)
    img4_off = decode_png(f"{work_dir}/pass4/baseq2/screenshots/p4_nobloom.png", 1280, 720, sample_grid=is_metal)
    img4_show = decode_png(f"{work_dir}/pass4/baseq2/screenshots/p4_showbloom.png", 1280, 720, sample_grid=is_metal)
    img5 = decode_png(f"{work_dir}/pass5/baseq2/screenshots/p5_warp.png", 1280, 720, sample_grid=is_metal)
    img6 = decode_png(f"{work_dir}/pass6/baseq2/screenshots/p6_msaa.png", 1280, 720, sample_grid=is_metal)
    img6_neutral = decode_png(f"{work_dir}/pass6/baseq2/screenshots/p6_msaa_neutral.png", 1280, 720, sample_grid=is_metal)
    img7_png = decode_png(f"{work_dir}/pass7/baseq2/screenshots/p7_4k.png", 3840, 2160, sample_grid=is_metal, return_rgb=True)
    img7_tga = decode_tga_rgb(f"{work_dir}/pass7/baseq2/screenshots/p7_4k.tga", 3840, 2160)
    img7_shot = decode_png(f"{work_dir}/pass7/baseq2/screenshots/p7_4k_shot.png", 3840, 2160, return_rgb=True)

    if img7_png["rgb"] != img7_tga:
        a, b = img7_png["rgb"], img7_tga
        diff_i = next((i for i in range(len(a)) if a[i] != b[i]), -1)
        px_i = diff_i // 3
        raise SystemExit(
            f"feature-check pass7 FAILED: 3840x2160 screenshotpng pixels != screenshottga raw readback "
            f"(first diff at ({px_i % 3840},{px_i // 3840}): png={tuple(a[px_i*3:px_i*3+3])} tga={tuple(b[px_i*3:px_i*3+3])})"
        )
    if img7_png["rgb"] != img7_shot["rgb"]:
        raise SystemExit("feature-check pass7 FAILED: 3840x2160 screenshotpng pixels != screenshot readback")

    if not is_metal:
        print(
            f"feature-check OK (null): map={map_name} "
            f"p1(tg={p1['tile_gamma']},bp={p1['bypass']},enc={p1['last_render_encoders']}) "
            f"p2(tg={p2['tile_gamma']},enc={p2['last_render_encoders']}) "
            f"p3(fb={p3['gamma_fallback']},enc={p3['last_render_encoders']}) "
            f"p4(bloom_passes={p4['bloom_passes']}) "
            f"p5(warp_frames={p5['warp_frames']}) "
            f"p6(samples={p6['samples']},fb={p6['gamma_fallback']}) "
            f"p7(3840x2160_byte_identical=1) invalid=0 threads=0"
        )
        sys.exit(0)

    for tag, img in (("p1_neutral", img1), ("p2_gamma", img2), ("p3_fallback", img3),
                     ("p4_bloom", img4), ("p5_warp", img5), ("p6_msaa", img6), ("p7_4k", img7_png)):
        if img["non_black_pct"] < 50.0:
            raise SystemExit(f"PNG mostly blank/black ({tag}): non_black={img['non_black_pct']:.2f}% (< 50%), mean_luma={img['mean_luma']:.2f}")
        if img["unique_colors"] < 64:
            raise SystemExit(f"3D colour check failed ({tag}): unique_colors={img['unique_colors']} (< 64)")

    if img2["mean_luma"] <= img1["mean_luma"] + 5.0:
        raise SystemExit(
            f"feature-check pass2 gamma luminance FAILED: p2={img2['mean_luma']:.2f} <= p1={img1['mean_luma']:.2f} + 5.0"
        )

    mae_sum = 0.0
    for a, b in zip(img2["samples"], img3["samples"]):
        mae_sum += abs(a[0] - b[0]) + abs(a[1] - b[1]) + abs(a[2] - b[2])
    mae_255 = mae_sum / (len(img2["samples"]) * 3.0)
    if mae_255 > 0.5:
        raise SystemExit(
            f"feature-check pass3 fallback gamma MAE FAILED: mae={mae_255:.4f}/255 (> 0.5/255)"
        )

    def diff_stats(a_img, b_img):
        changed = 0
        mad = 0.0
        for a, b in zip(a_img["samples"], b_img["samples"]):
            d = abs(a[0] - b[0]) + abs(a[1] - b[1]) + abs(a[2] - b[2])
            if d > 3:
                changed += 1
            mad += d
        n = len(a_img["samples"])
        return (100.0 * changed / n if n else 0.0), (mad / (n * 3.0) if n else 0.0)

    bloom_vs_p1_pct, bloom_vs_p1_mad = diff_stats(img4, img1)
    bloom_vs_off_pct, bloom_vs_off_mad = diff_stats(img4, img4_off)
    if bloom_vs_p1_pct < 0.5 or bloom_vs_off_pct < 0.2 or img4_show["non_black_pct"] <= 0.0:
        raise SystemExit(
            f"feature-check pass4 bloom diff FAILED: vs_p1={bloom_vs_p1_pct:.2f}% (mad={bloom_vs_p1_mad:.2f}) "
            f"vs_nobloom={bloom_vs_off_pct:.2f}% (mad={bloom_vs_off_mad:.2f}) showbloom_nonblack={img4_show['non_black_pct']:.2f}%"
        )

    warp_pct, warp_mad = diff_stats(img5, img1)
    if warp_pct < 5.0 or warp_mad < 1.0:
        raise SystemExit(f"feature-check pass5 waterwarp diff FAILED: changed={warp_pct:.2f}% mad={warp_mad:.2f}")

    if img6["mean_luma"] <= img6_neutral["mean_luma"] + 5.0:
        raise SystemExit(
            f"feature-check pass6 MSAA+gamma luminance FAILED: p6={img6['mean_luma']:.2f} <= p6_neutral={img6_neutral['mean_luma']:.2f} + 5.0"
        )

    print(
        f"feature-check OK: map={map_name} "
        f"p1_luma={img1['mean_luma']:.2f}(enc={p1['last_render_encoders']},tg={p1['tile_gamma']},bp={p1['bypass']}) "
        f"p2_luma={img2['mean_luma']:.2f}(enc={p2['last_render_encoders']},tg={p2['tile_gamma']}) "
        f"p3_mae={mae_255:.4f}/255(enc={p3['last_render_encoders']},fb={p3['gamma_fallback']}) "
        f"p4_bloom(passes={p4['bloom_passes']},vs_p1={bloom_vs_p1_pct:.2f}%,vs_off={bloom_vs_off_pct:.2f}%,show={img4_show['non_black_pct']:.2f}%) "
        f"p5_warp(frames={p5['warp_frames']},changed={warp_pct:.2f}%) "
        f"p6_msaa(samples={p6['samples']},luma={img6_neutral['mean_luma']:.2f}->{img6['mean_luma']:.2f},fb={p6['gamma_fallback']}) "
        f"p7_4k(3840x2160_byte_identical=1) pso_after_frame1=0 invalid=0 threads=0"
    )
else:
    raise SystemExit(f"unknown verify_shot_output mode: {mode}")
PY
}

run_pacing_check() {
  need_built
  need_data
  local Q2M_OFFSCREEN_HOME="$Q2M_WORK/pacing" Q2M_SIZE=640x480
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  run_offscreen 30 "$Q2M_LOG_DIR/q2-metal-pacing.log" "" \
    +set cl_async 1 +set cl_maxfps 125 +set r_maxfps 240 +set cl_warn_on_fps_rounding 1 \
    +map demo1 +wait 400 +echo PACING '$r_fps' '$cl_mps' +quit
  grep -E 'PACING |will be rounded' "$console" || die "missing pacing counters"
  if grep -q 'will be rounded' "$console" || ! grep -Eq 'PACING (23[89]|24[012]) 125$' "$console"; then
    die "expected 238–242 fps and 125 moves/s without rounding"
  fi
}

run_shot_menu() {
  need_built
  need_data
  local size="${1:-$Q2M_SIZE}"
  local logfile="$Q2M_LOG_DIR/q2-metal-shot-menu-${size}.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  local shot_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/q2m_menu.png"
  local tracefile="${Q2M_FLIP_TRACE:-$Q2M_WORK/shot-menu-${size}-flip.trace}"

  rm -f "$shot_png" "$tracefile"
  say "running off-screen shot menu ($size)"
  Q2M_SIZE="$size" Q2M_STATS="${Q2M_STATS:-10}" Q2M_FLIP_TRACE="$tracefile" \
    run_offscreen 120 "$logfile" "" \
    +set r_screenshot_async 0 +set gl_clear 1 +set gl_clearcolor black \
    +set scr_conspeed 0 +set con_height 0.5 \
    +pushmenu main +toggleconsole \
    +echo "Q2MTL_2D_CHECK 0123456789 ABCDEFGHIJKLMNOPQRSTUVWXYZ" \
    +wait 20 +screenshotpng q2m_menu +wait 2 +quit

  local combined="$Q2M_WORK/shot-menu-${size}-combined.log"
  cat "$logfile" "$console" >"$combined" 2>/dev/null || cat "$logfile" >"$combined"

  [[ -f "$shot_png" ]] || { tail -40 "$combined" >&2; die "shot menu PNG not written: $shot_png"; }

  local has_metallib=0
  [[ -f "$Q2M_BUILD/q2pro.metallib" ]] && has_metallib=1

  verify_shot_output menu "$shot_png" "$size" "$combined" "$has_metallib"

  if grep -q "backend=metal" "$combined"; then
    [[ -s "$tracefile" ]] || die "Q2M_FLIP_TRACE file missing or empty: $tracefile"
    python3 "$SHARED/applauncher/flipread.py" --window 4 "$tracefile" || die "flipread.py failed on $tracefile"
  fi
}

run_shot_map() {
  need_built
  need_data
  local map="${1:?map name required}"
  local size="${2:-$Q2M_SIZE}"
  local logfile="$Q2M_LOG_DIR/q2-metal-shot-${map}-${size}.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  local shot_name="q2m_${map}"
  local shot_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/${shot_name}.png"
  local tracefile="${Q2M_FLIP_TRACE:-$Q2M_WORK/shot-${map}-${size}-flip.trace}"

  rm -f "$shot_png" "$tracefile"
  say "running off-screen shot $map ($size)"

  Q2M_SIZE="$size" Q2M_STATS="${Q2M_STATS:-10}" Q2M_FLIP_TRACE="$tracefile" \
    run_offscreen 120 "$logfile" "" \
    +set deathmatch 0 +set coop 0 +set cheats 1 +set r_screenshot_async 0 +set gl_clear 1 +set gl_clearcolor black \
    +set gl_fog 1 +set fixedtime 16 \
    +map "$map" +wait 60 +screenshotpng "$shot_name" +wait 2 +quit

  local combined="$Q2M_WORK/shot-${map}-${size}-combined.log"
  cat "$logfile" "$console" >"$combined" 2>/dev/null || cat "$logfile" >"$combined"

  [[ -f "$shot_png" ]] || { tail -40 "$combined" >&2; die "shot $map PNG not written: $shot_png"; }

  local has_metallib=0
  [[ -f "$Q2M_BUILD/q2pro.metallib" ]] && has_metallib=1

  verify_shot_output map "$shot_png" "$size" "$combined" "$has_metallib" "$map"

  if grep -q "backend=metal" "$combined"; then
    [[ -s "$tracefile" ]] || die "Q2M_FLIP_TRACE file missing or empty: $tracefile"
    python3 "$SHARED/applauncher/flipread.py" --window 4 "$tracefile" || die "flipread.py failed on $tracefile"
  fi
}

run_fog_check() {
  need_built
  need_data
  local map="${1:-demo1}"
  local size="${2:-1280x720}"
  local fog_spec="${Q2M_TEST_FOG:-0.02 0.8 0.8 0.8}"
  local logfile="$Q2M_LOG_DIR/q2-metal-shot-${map}-fog-${size}.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  local base_name="q2m_${map}_fogbase"
  local fog_name="q2m_${map}_fog"
  local base_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/${base_name}.png"
  local fog_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/${fog_name}.png"
  local tracefile="${Q2M_FLIP_TRACE:-$Q2M_WORK/shot-${map}-fog-${size}-flip.trace}"

  rm -f "$base_png" "$fog_png" "$tracefile"
  say "running off-screen frozen fog-check $map ($size, fog='$fog_spec')"

  Q2M_SIZE="$size" Q2M_STATS="${Q2M_STATS:-10}" Q2M_FLIP_TRACE="$tracefile" \
    run_offscreen 120 "$logfile" "" \
    +set deathmatch 0 +set coop 0 +set cheats 1 +set r_screenshot_async 0 +set gl_clear 1 +set gl_clearcolor black \
    +set gl_fog 1 +set fixedtime 16 +set scr_showpause 0 \
    +map "$map" +wait 60 +pause +wait 2 \
    +screenshotpng "$base_name" +wait 2 \
    +q2m_test_fog "$fog_spec" +wait 2 \
    +screenshotpng "$fog_name" +wait 2 +quit

  local combined="$Q2M_WORK/shot-${map}-fog-${size}-combined.log"
  cat "$logfile" "$console" >"$combined" 2>/dev/null || cat "$logfile" >"$combined"

  [[ -f "$base_png" ]] || { tail -40 "$combined" >&2; die "fog-check baseline PNG not written: $base_png"; }
  [[ -f "$fog_png" ]] || { tail -40 "$combined" >&2; die "fog-check fog PNG not written: $fog_png"; }

  local has_metallib=0
  [[ -f "$Q2M_BUILD/q2pro.metallib" ]] && has_metallib=1

  verify_shot_output fog "$base_png" "$fog_png" "$size" "$combined" "$has_metallib" "$map" "$fog_spec"

  if grep -q "backend=metal" "$combined"; then
    [[ -s "$tracefile" ]] || die "Q2M_FLIP_TRACE file missing or empty: $tracefile"
    python3 "$SHARED/applauncher/flipread.py" --window 4 "$tracefile" || die "flipread.py failed on $tracefile"
  fi
}

run_entity_check() {
  need_built
  need_data
  local map="${1:-demo1}"
  local size="${2:-1280x720}"
  local logfile="$Q2M_LOG_DIR/q2-metal-entity-${map}-${size}.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  local cfg="$Q2M_OFFSCREEN_HOME/baseq2/q2m_entity.cfg"
  local gun1_name="q2m_${map}_gun1"
  local gun0_name="q2m_${map}_gun0"
  local shad_name="q2m_${map}_shadows"
  local tris_name="q2m_${map}_showtris"
  local gun1_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/${gun1_name}.png"
  local gun0_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/${gun0_name}.png"
  local shad_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/${shad_name}.png"
  local tris_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/${tris_name}.png"
  local tracefile="${Q2M_FLIP_TRACE:-$Q2M_WORK/entity-${map}-${size}-flip.trace}"

  mkdir -p "$Q2M_OFFSCREEN_HOME/baseq2"
  rm -f "$gun1_png" "$gun0_png" "$shad_png" "$tris_png" "$tracefile"
  {
    print -r -- "set deathmatch 0"
    print -r -- "set coop 0"
    print -r -- "set cheats 1"
    print -r -- "set r_screenshot_async 0"
    print -r -- "set gl_clear 1"
    print -r -- "set gl_clearcolor black"
    print -r -- "set gl_fog 1"
    print -r -- "set fixedtime 16"
    print -r -- "set scr_showpause 0"
    print -r -- "set cl_gun 1"
    print -r -- "set gl_shadows 0"
    print -r -- "set gl_showtris 0"
    print -r -- "map $map"
    print -r -- "wait 60"
    print -r -- "pause"
    print -r -- "wait 2"
    print -r -- "screenshotpng $gun1_name"
    print -r -- "wait 2"
    print -r -- "set cl_gun 0"
    print -r -- "wait 2"
    print -r -- "screenshotpng $gun0_name"
    print -r -- "wait 2"
    print -r -- "set cl_gun 1"
    print -r -- "set gl_shadows 1"
    print -r -- "wait 2"
    print -r -- "screenshotpng $shad_name"
    print -r -- "wait 2"
    print -r -- "set gl_shadows 0"
    print -r -- "set gl_showtris 1"
    print -r -- "wait 2"
    print -r -- "screenshotpng $tris_name"
    print -r -- "wait 2"
    print -r -- "set gl_showtris 0"
    print -r -- "quit"
  } >"$cfg"

  say "running off-screen frozen entity-check $map ($size: cl_gun 1 vs 0, gl_shadows 1, gl_showtris 1)"
  Q2M_SIZE="$size" Q2M_STATS="${Q2M_STATS:-10}" Q2M_FLIP_TRACE="$tracefile" \
    run_offscreen 120 "$logfile" "" +exec q2m_entity.cfg

  local combined="$Q2M_WORK/entity-${map}-${size}-combined.log"
  cat "$logfile" "$console" >"$combined" 2>/dev/null || cat "$logfile" >"$combined"

  local f
  for f in "$gun1_png" "$gun0_png" "$shad_png" "$tris_png"; do
    [[ -f "$f" ]] || { tail -40 "$combined" >&2; die "entity-check PNG not written: $f"; }
  done

  local has_metallib=0
  [[ -f "$Q2M_BUILD/q2pro.metallib" ]] && has_metallib=1

  verify_shot_output entity "$gun1_png" "$gun0_png" "$shad_png" "$tris_png" "$size" "$combined" "$has_metallib" "$map"

  if grep -q "backend=metal" "$combined"; then
    [[ -s "$tracefile" ]] || die "Q2M_FLIP_TRACE file missing or empty: $tracefile"
    python3 "$SHARED/applauncher/flipread.py" --window 4 "$tracefile" || die "flipread.py failed on $tracefile"
  fi
}

run_bot_check() {
  need_built
  need_data
  local Q2M_OFFSCREEN_HOME="$Q2M_WORK/bot-check" Q2M_SIZE=640x480
  local base="$Q2M_OFFSCREEN_HOME/baseq2" log="$Q2M_LOG_DIR/q2-metal-bots.log"
  local console="$base/logs/console.log" menu="$Q2M_SRC/src/client/ui/q2pro.menu"
  mkdir -p "$base"
  rm -f "$base"/screenshots/bot[123].png(N)
  print -rl -- 'map demo1' 'wait 30' +attack 'wait 3' -attack 'wait 17' \
    'screenshotpng bot1' 'wait 80' 'screenshotpng bot2' 'wait 80' \
    'screenshotpng bot3' 'wait 90' quit >"$base/bots.cfg"
  run_offscreen 120 "$log" "" +set deathmatch 1 +set coop 0 +set cheats 1 +set fixedtime 100 \
    +set cl_async 0 +set maxclients 8 +set bot_count 4 +set spectator 1 +set gl_brightskin 1 \
    +set r_screenshot_async 0 +exec bots.cfg
  cat "$console" >>"$log"
  verify_shot_output bots "$log" "$base"/screenshots/bot{1,2,3}.png

  local scenario dm cooperative count
  for scenario in single coop empty; do
    dm=0 cooperative=0 count=4
    [[ $scenario != coop ]] || cooperative=1
    [[ $scenario != empty ]] || { dm=1; count=0; }
    run_offscreen 60 "$log.$scenario" "" +set spectator 0 +set fixedtime 100 +set cheats 1 \
      +set deathmatch "$dm" +set coop "$cooperative" \
      +set bot_count "$count" +map demo1 +wait 40 +quit
    grep -q '==== ShutdownGame ====' "$console" || die "$scenario did not shut down"
    if grep -q 'bot .* players/' "$console"; then die "unexpected bot in $scenario"; fi
  done

  local begin
  begin=$(sed -n 's/^.*"begin game!" "\(.*\)"$/\1/p' "$menu")
  [[ -n "$begin" ]] || die "missing Start Server action"
  print -r -- "$begin" >"$base/start.cfg"
  print -r -- 'sv addbot "   "; sv addbot ABCDEFGHIJKLMNOP' >"$base/names.cfg"
  run_offscreen 60 "$log.commands" "" +set spectator 0 +set cheats 1 +set fixedtime 100 \
    +set coop 0 +set maxclients 2 +set bot_count 8 +set _ui_nextserver demo1 \
    +pushmenu startserver +wait 3 +exec start.cfg +wait 40 +removebots +wait 5 +addbot Ace +wait 5 +sv addbot Pat \
    +wait 5 +addbot 2 +wait 5 +sv removebots +wait 5 +exec names.cfg +wait 5 +quit
  grep -q "==== ShutdownGame ====" "$console" || die "command test did not shut down"
  for scenario in Bot8 Ace Pat Bot3 Bot4; do
    grep -q "bot $scenario ticks=" "$console" || die "missing bot $scenario in command test"
  done
  grep -Fq 'bot ABCDEFGHIJKLMNO players/male/tris.md2' "$console" || die "bad custom bot name"
  [[ $(grep -c 'bot .* players/' "$console") == 13 ]] || die "unexpected command spawn count"
  say "bot-check OK: single player, coop, empty DM, Start Server, addbot and removebots"
}

run_feature_check() {
  need_built
  need_data
  local map="${1:-demo1}"
  local fc_dir="$Q2M_WORK/feature-check"
  local saved_home="$Q2M_OFFSCREEN_HOME"
  rm -rf "$fc_dir"
  mkdir -p "$fc_dir"

  _fc_run_pass() {
    local pnum=$1 size=$2 inplace=$3; shift 3
    local pdir="$fc_dir/pass${pnum}"
    local logfile="$Q2M_LOG_DIR/q2-metal-feature-pass${pnum}.log"
    local console="$pdir/baseq2/logs/console.log"
    local combined="$fc_dir/pass${pnum}-combined.log"
    mkdir -p "$pdir/baseq2"
    Q2M_OFFSCREEN_HOME="$pdir" Q2M_SIZE="$size" Q2M_STATS="${Q2M_STATS:-10}" \
      Q2M_INPLACE_GAMMA="$inplace" \
      run_offscreen 180 "$logfile" "" "$@"
    cat "$logfile" "$console" >"$combined" 2>/dev/null || cat "$logfile" >"$combined"
  }

  local -a base_args=(
    +set deathmatch 0 +set coop 0 +set cheats 1 +set r_screenshot_async 0 +set gl_clear 1 +set gl_clearcolor black
    +set gl_fog 1 +set fixedtime 16 +set scr_showpause 0 +set con_notifylines 0 +set vid_hwgamma 1
  )

  say "feature-check pass 1/7: neutral default (1280x720)"
  _fc_run_pass 1 1280x720 1 "${base_args[@]}" \
    +set vid_gamma 1 +set gl_bloom 0 +set gl_waterwarp 0 +set gl_multisamples 0 \
    +map "$map" +wait 60 +pause +wait 2 +screenshotpng p1_neutral +wait 2 +quit

  say "feature-check pass 2/7: in-place tile gamma vid_gamma 0.7 (1280x720)"
  _fc_run_pass 2 1280x720 1 "${base_args[@]}" \
    +set vid_gamma 0.7 +set gl_bloom 0 +set gl_waterwarp 0 +set gl_multisamples 0 \
    +map "$map" +wait 60 +pause +wait 2 +screenshotpng p2_gamma +wait 2 +quit

  say "feature-check pass 3/7: fallback gamma Q2M_INPLACE_GAMMA=0 vid_gamma 0.7 (1280x720)"
  _fc_run_pass 3 1280x720 0 "${base_args[@]}" \
    +set vid_gamma 0.7 +set gl_bloom 0 +set gl_waterwarp 0 +set gl_multisamples 0 \
    +map "$map" +wait 60 +pause +wait 2 +screenshotpng p3_fallback +wait 2 +quit

  say "feature-check pass 4/7: bloom gl_bloom 1 with quad shell (1280x720)"
  local p4_cfg="$fc_dir/pass4/baseq2/q2m_p4.cfg"
  mkdir -p "$fc_dir/pass4/baseq2"
  {
    print -r -- "map $map"
    print -r -- "wait 50"
    print -r -- "give all"
    print -r -- "wait 4"
    print -r -- "use quad damage"
    print -r -- "wait 8"
    print -r -- "pause"
    print -r -- "wait 2"
    print -r -- "screenshotpng p4_bloom"
    print -r -- "wait 2"
    print -r -- "set gl_showbloom 1"
    print -r -- "wait 2"
    print -r -- "screenshotpng p4_showbloom"
    print -r -- "wait 2"
    print -r -- "set gl_showbloom 0"
    print -r -- "set gl_bloom 0"
    print -r -- "wait 2"
    print -r -- "screenshotpng p4_nobloom"
    print -r -- "wait 2"
    print -r -- "set gl_bloom 1"
    print -r -- "wait 2"
    print -r -- "quit"
  } >"$p4_cfg"
  _fc_run_pass 4 1280x720 1 "${base_args[@]}" \
    +set vid_gamma 1 +set gl_bloom 1 +set gl_bloom_sigma 4 +set gl_waterwarp 0 +set gl_multisamples 0 \
    +exec q2m_p4.cfg

  say "feature-check pass 5/7: underwater waterwarp (1280x720)"
  _fc_run_pass 5 1280x720 1 "${base_args[@]}" \
    +set vid_gamma 1 +set gl_bloom 0 +set gl_waterwarp 1 +set q2m_test_underwater 1 +set gl_multisamples 0 \
    +map "$map" +wait 60 +pause +wait 2 +screenshotpng p5_warp +wait 2 +quit

  say "feature-check pass 6/7: MSAA 4x + vid_gamma 0.7 fallback (1280x720)"
  local p6_cfg="$fc_dir/pass6/baseq2/q2m_p6.cfg"
  mkdir -p "$fc_dir/pass6/baseq2"
  {
    print -r -- "map $map"
    print -r -- "wait 60"
    print -r -- "pause"
    print -r -- "wait 2"
    print -r -- "screenshotpng p6_msaa"
    print -r -- "wait 2"
    print -r -- "set vid_gamma 1"
    print -r -- "wait 2"
    print -r -- "screenshotpng p6_msaa_neutral"
    print -r -- "wait 2"
    print -r -- "set vid_gamma 0.7"
    print -r -- "wait 2"
    print -r -- "quit"
  } >"$p6_cfg"
  _fc_run_pass 6 1280x720 1 "${base_args[@]}" \
    +set vid_gamma 0.7 +set gl_bloom 0 +set gl_waterwarp 0 +set gl_multisamples 4 \
    +exec q2m_p6.cfg

  say "feature-check pass 7/7: 4K 3840x2160 screenshotpng vs raw readback"
  _fc_run_pass 7 3840x2160 1 "${base_args[@]}" \
    +set vid_gamma 1 +set gl_bloom 0 +set gl_waterwarp 0 +set gl_multisamples 0 \
    +map "$map" +wait 60 +pause +wait 2 \
    +screenshotpng p7_4k \
    +screenshottga p7_4k \
    +screenshotpng p7_4k_shot +wait 2 +quit

  Q2M_OFFSCREEN_HOME="$saved_home"

  local f
  for f in \
    "$fc_dir/pass1/baseq2/screenshots/p1_neutral.png" \
    "$fc_dir/pass2/baseq2/screenshots/p2_gamma.png" \
    "$fc_dir/pass3/baseq2/screenshots/p3_fallback.png" \
    "$fc_dir/pass4/baseq2/screenshots/p4_bloom.png" \
    "$fc_dir/pass4/baseq2/screenshots/p4_nobloom.png" \
    "$fc_dir/pass4/baseq2/screenshots/p4_showbloom.png" \
    "$fc_dir/pass5/baseq2/screenshots/p5_warp.png" \
    "$fc_dir/pass6/baseq2/screenshots/p6_msaa.png" \
    "$fc_dir/pass6/baseq2/screenshots/p6_msaa_neutral.png" \
    "$fc_dir/pass7/baseq2/screenshots/p7_4k.png" \
    "$fc_dir/pass7/baseq2/screenshots/p7_4k.tga" \
    "$fc_dir/pass7/baseq2/screenshots/p7_4k_shot.png"; do
    [[ -f "$f" ]] || die "feature-check output missing: $f"
  done

  local has_metallib=0
  [[ -f "$Q2M_BUILD/q2pro.metallib" ]] && has_metallib=1

  verify_shot_output feature "$fc_dir" "$map" "$has_metallib"
}

run_shot() {
  if [[ "${1:-}" == menu ]]; then
    shift
    run_shot_menu "${1:-$Q2M_SIZE}"
    return 0
  fi
  if [[ -n "${1:-}" && ! "$1" =~ '^[0-9]+x[0-9]+$' ]]; then
    local map="$1"
    shift
    run_shot_map "$map" "${1:-$Q2M_SIZE}"
    return 0
  fi
  need_built
  need_data
  local size="${1:-$Q2M_SIZE}"
  local clear_color="${Q2M_CLEAR_COLOR:-#3399cc}"
  local logfile="$Q2M_LOG_DIR/q2-metal-shot.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  local shot_png="$Q2M_OFFSCREEN_HOME/baseq2/screenshots/q2m_shot.png"
  local tracefile="${Q2M_FLIP_TRACE:-$Q2M_WORK/shot-flip.trace}"

  rm -f "$shot_png" "$tracefile"
  say "running off-screen shot ($size, clear=$clear_color)"
  Q2M_SIZE="$size" Q2M_STATS="${Q2M_STATS:-10}" Q2M_FLIP_TRACE="$tracefile" \
    run_offscreen 120 "$logfile" "" \
    +set gl_clear 1 +set gl_clearcolor "$clear_color" +set r_screenshot_async 0 \
    +wait 30 +screenshotpng q2m_shot +wait 2 +quit

  local combined="$Q2M_WORK/shot-combined.log"
  cat "$logfile" "$console" >"$combined" 2>/dev/null || cat "$logfile" >"$combined"

  [[ -f "$shot_png" ]] || { tail -40 "$combined" >&2; die "shot PNG not written: $shot_png"; }

  local has_metallib=0
  [[ -f "$Q2M_BUILD/q2pro.metallib" ]] && has_metallib=1

  verify_shot_output clear "$shot_png" "$size" "$clear_color" "$combined" "$has_metallib"

  if grep -q "backend=metal" "$combined"; then
    [[ -s "$tracefile" ]] || die "Q2M_FLIP_TRACE file missing or empty: $tracefile"
    python3 "$SHARED/applauncher/flipread.py" --window 4 "$tracefile" || die "flipread.py failed on $tracefile"
  fi
}

run_restart_test() {
  need_built
  need_data
  local count="${1:-20}"
  local logfile="$Q2M_LOG_DIR/q2-metal-restart-test.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  local cfg="$Q2M_OFFSCREEN_HOME/baseq2/q2m_restart.cfg"

  mkdir -p "$Q2M_OFFSCREEN_HOME/baseq2"
  {
    print -r -- "set cl_allow_vid_restart 1"
    print -r -- "set gl_clear 1"
    print -r -- "wait 4"
    local i
    for (( i = 1; i <= count; i++ )); do
      print -r -- "vid_restart force"
      print -r -- "wait 4"
    done
    print -r -- "quit"
  } >"$cfg"

  say "running off-screen ${count}x vid_restart leak test ($Q2M_SIZE)"
  run_offscreen 240 "$logfile" "" +exec q2m_restart.cfg

  local combined="$Q2M_WORK/restart-combined.log"
  if [[ -s "$console" ]]; then
    cp -f "$console" "$combined"
  else
    cp -f "$logfile" "$combined"
  fi

  local has_metallib=0
  [[ -f "$Q2M_BUILD/q2pro.metallib" ]] && has_metallib=1

  python3 - "$combined" "$logfile" "$count" "$has_metallib" <<'PY'
import re, sys

console_txt = open(sys.argv[1], errors="replace").read()
stdout_txt = open(sys.argv[2], errors="replace").read()
want = int(sys.argv[3])
has_metallib = int(sys.argv[4]) != 0

src = stdout_txt if "q2m: init complete" in stdout_txt else console_txt
inits = re.findall(r"q2m: init complete[^\n]*", src)
shuts = re.findall(r"q2m: shutdown complete[^\n]*", src)

if len(inits) < want + 1 or len(shuts) < want + 1 or len(inits) != len(shuts):
    raise SystemExit(f"expected >= {want + 1} balanced init/shutdown pairs, got inits={len(inits)} shutdowns={len(shuts)}")

for idx, line in enumerate(shuts):
    m_t = re.search(r"\bthreads=(\d+)\b", line)
    if not m_t or int(m_t.group(1)) != 0:
        raise SystemExit(f"shutdown #{idx} leaked presenter threads: {line}")

for label, txt in (("console", console_txt), ("stdout", stdout_txt)):
    if "q2m: invalid " in txt:
        raise SystemExit(f"found 'q2m: invalid ' in {label}")
    if "Z_LeakTest" in txt:
        raise SystemExit(f"Z_LeakTest error in {label}")
    for m in re.finditer(r"\binvalid=(\d+)\b", txt):
        if int(m.group(1)) != 0:
            raise SystemExit(f"non-zero invalid={m.group(1)} in {label}")

is_metal = any("backend=metal" in line for line in inits)
if is_metal:
    init_allocs = []
    for line in inits:
        m_a = re.search(r"\balloc=(\d+)\b", line)
        if not m_a:
            raise SystemExit(f"missing alloc= in init line: {line}")
        init_allocs.append(int(m_a.group(1)))

    shut_allocs = []
    for line in shuts:
        m_a = re.search(r"\balloc=(\d+)\b", line)
        if not m_a:
            raise SystemExit(f"missing alloc= in shutdown line: {line}")
        shut_allocs.append(int(m_a.group(1)))

    steady = init_allocs[2:]
    lo, hi = min(steady), max(steady)
    base = steady[0]
    drift = ((hi - lo) / base * 100.0) if base > 0 else (0.0 if hi == 0 else 100.0)
    if drift > 5.0:
        raise SystemExit(f"init alloc drifted {drift:.2f}% (>5%) across restarts #2..#{want}: min={lo} max={hi} all={steady}")

    s_steady = shut_allocs[2:]
    s_lo, s_hi = min(s_steady), max(s_steady)
    s_base = s_steady[0]
    s_drift = ((s_hi - s_lo) / s_base * 100.0) if s_base > 0 else (0.0 if s_hi == 0 else 100.0)
    if s_base >= 1024 * 1024 and s_drift > 5.0:
        raise SystemExit(f"shutdown alloc drifted {s_drift:.2f}% (>5%) across restarts #2..#{want}: min={s_lo} max={s_hi} all={s_steady}")
    if base > 0 and s_hi > hi:
        raise SystemExit(f"shutdown alloc {s_hi} exceeded init alloc {hi}")

    cached_hits = len(re.findall(r"q2m: metallib loaded[^\n]*\bcached=1\b", src))
    if has_metallib and cached_hits < want:
        raise SystemExit(f"expected >= {want} cached metallib loads across restarts, got {cached_hits}")

    print(f"restart-test OK: {len(inits) - 1} vid_restarts, threads=0 on all shutdowns, "
          f"init alloc steady min={lo} max={hi} drift={drift:.2f}% (<=5%), "
          f"shutdown alloc steady min={s_lo} max={s_hi} drift={s_drift:.2f}% (<=5%), "
          f"cached_metallib={cached_hits}")
else:
    print(f"restart-test OK (null): {len(inits) - 1} vid_restarts, threads=0 on all shutdowns")
PY
}

run_timedemo() {
  need_built
  need_data
  local name="${1:-q2demo1}"
  local logfile="$Q2M_LOG_DIR/q2-metal-timedemo.log"
  local keylog="$Q2M_WORK/timedemo-keys.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"

  say "running headless timedemo $name ($Q2M_SIZE)"
  run_offscreen 180 "$logfile" "$keylog" +set timedemo 1 +set nextserver quit +demo "$name"

  local combined="$Q2M_WORK/timedemo-combined.log"
  cat "$logfile" "$console" >"$combined" 2>/dev/null || cat "$logfile" >"$combined"

  local fps_line shutdown_line stats_line
  fps_line=$(grep -E '[0-9]+ frames, .* fps' "$combined" | tail -1 || true)
  [[ -n "$fps_line" ]] || { tail -40 "$combined" >&2; die "timedemo missing frames/fps line"; }
  say "timedemo: $fps_line"

  shutdown_line=$(grep -E 'q2m: shutdown complete' "$combined" | tail -1 || true)
  [[ -n "$shutdown_line" ]] || { tail -40 "$combined" >&2; die "timedemo missing q2m: shutdown complete"; }
  say "$shutdown_line"

  stats_line=$(grep -E 'q2m: stats ' "$combined" | tail -1 || true)
  [[ -n "$stats_line" ]] || die "timedemo missing q2m: stats line"
  say "$stats_line"

  python3 - "$combined" "$shutdown_line" <<'PY'
import re, sys

text = open(sys.argv[1]).read()
shutdown = sys.argv[2]

def get_int(line, key):
    m = re.search(rf'\b{key}=(\d+)\b', line)
    if not m:
        raise SystemExit(f"missing {key}= in: {line}")
    return int(m.group(1))

draws = get_int(shutdown, "draws")
world_vbo = get_int(shutdown, "world_vbo")
lm_updates = get_int(shutdown, "lightmap_updates")
uau_other = get_int(shutdown, "upload_after_use_other")
invalid = get_int(shutdown, "invalid")

if draws <= 0:
    raise SystemExit(f"expected draws > 0, got {draws}")
if world_vbo != 1:
    raise SystemExit(f"expected world_vbo=1, got {world_vbo}")
if lm_updates <= 0:
    raise SystemExit(f"expected lightmap_updates > 0, got {lm_updates}")
if uau_other != 0:
    raise SystemExit(f"expected upload_after_use_other=0, got {uau_other}")
if invalid != 0:
    raise SystemExit(f"expected invalid=0, got {invalid}")
if "q2m: invalid " in text:
    raise SystemExit("found 'q2m: invalid ' line in timedemo log")
print(f"timedemo check OK: draws={draws} world_vbo={world_vbo} lightmap_updates={lm_updates} upload_after_use_other={uau_other} invalid={invalid}")
PY

  [[ -s "$keylog" ]] || die "timedemo produced empty keylog: $keylog"
  zsh "$ROOT/scripts/check-q2m-shaders.zsh" --keys-only --strict-core "$keylog"
}

run_soak() {
  need_built
  need_data
  local logfile="$Q2M_LOG_DIR/q2-metal-soak.log"
  local keylog="$Q2M_WORK/keys.log"
  local console="$Q2M_OFFSCREEN_HOME/baseq2/logs/console.log"
  local cfg="$Q2M_OFFSCREEN_HOME/baseq2/q2m_soak.cfg"

  mkdir -p "$Q2M_OFFSCREEN_HOME/baseq2"
  {
    print -r -- "set deathmatch 0"
    print -r -- "set coop 0"
    print -r -- "set cheats 1"
    print -r -- "set cl_allow_vid_restart 1"
    print -r -- "map demo1"
    print -r -- "wait 10"
    print -r -- "set gl_showtris 15"
    print -r -- "wait 60"
    print -r -- "set gl_showtris 0"
    print -r -- "set gl_shadows 1"
    print -r -- "wait 60"
    print -r -- "set gl_shadows 0"
    print -r -- "set gl_celshading 1"
    print -r -- "wait 60"
    print -r -- "set gl_celshading 0"
    print -r -- "set gl_brightskin 1"
    print -r -- "wait 30"
    print -r -- "set gl_brightskin 0"
    print -r -- "set gl_bloom 1"
    print -r -- "set gl_bloom_sigma 6"
    print -r -- "wait 30"
    print -r -- "set gl_showbloom 1"
    print -r -- "wait 15"
    print -r -- "set gl_showbloom 0"
    print -r -- "set gl_bloom_sigma 4"
    print -r -- "wait 15"
    print -r -- "set gl_bloom 0"
    print -r -- "set gl_waterwarp 1"
    print -r -- "set q2m_test_underwater 1"
    print -r -- "wait 60"
    print -r -- "set q2m_test_underwater 0"
    print -r -- "set gl_waterwarp 0"
    print -r -- 'set q2m_test_fog "0.02 0.5 0.5 0.5"'
    print -r -- "wait 60"
    print -r -- 'set q2m_test_fog ""'
    print -r -- "set vid_gamma 0.7"
    print -r -- "wait 60"
    print -r -- "set vid_gamma 1"
    local i
    for (( i = 1; i <= 20; i++ )); do
      print -r -- "vid_restart force"
      print -r -- "wait 2"
    done
    print -r -- "quit"
  } >"$cfg"

  say "running headless feature soak + 20x vid_restart ($Q2M_SIZE)"
  Q2M_STATS="${Q2M_STATS:-300}" run_offscreen 240 "$logfile" "$keylog" +exec q2m_soak.cfg

  local combined="$Q2M_WORK/soak-combined.log"
  if [[ -s "$console" ]]; then
    cp -f "$console" "$combined"
  else
    cp -f "$logfile" "$combined"
  fi

  python3 - "$combined" "$logfile" <<'PY'
import re, sys

console_txt = open(sys.argv[1]).read()
stdout_txt = open(sys.argv[2]).read()

src = stdout_txt if "q2m: init complete" in stdout_txt else console_txt
inits = len(re.findall(r'q2m: init complete', src))
shutdowns = len(re.findall(r'q2m: shutdown complete', src))

if inits < 20 or shutdowns < 20 or inits != shutdowns:
    raise SystemExit(f"expected >=20 balanced init/shutdown pairs, got inits={inits} shutdowns={shutdowns}")

for label, txt in (("console", console_txt), ("stdout", stdout_txt)):
    if "q2m: invalid " in txt:
        bad = [l for l in txt.splitlines() if "q2m: invalid " in l][:10]
        raise SystemExit(f"found invalid lines in {label}:\n" + "\n".join(bad))
    if "Z_LeakTest" in txt:
        bad = [l for l in txt.splitlines() if "Z_LeakTest" in l][:10]
        raise SystemExit(f"Z_LeakTest error in {label}:\n" + "\n".join(bad))
    for m in re.finditer(r'\binvalid=(\d+)\b', txt):
        if int(m.group(1)) != 0:
            raise SystemExit(f"non-zero invalid={m.group(1)} in {label}")
    for m in re.finditer(r'\bupload_after_use_other=(\d+)\b', txt):
        if int(m.group(1)) != 0:
            raise SystemExit(f"non-zero upload_after_use_other={m.group(1)} in {label}")

tile_gamma_vals = [int(m.group(1)) for m in re.finditer(r'\btile_gamma=(\d+)\b', src)]
if not tile_gamma_vals or max(tile_gamma_vals) == 0:
    raise SystemExit("expected tile_gamma > 0 during vid_gamma 0.7 soak phase")

shadow_vals = [int(m.group(1)) for m in re.finditer(r'\bshadow_draws=(\d+)\b', src)]
if not shadow_vals or max(shadow_vals) == 0:
    raise SystemExit("expected shadow_draws > 0 during gl_shadows 1 soak phase")

warp_vals = [int(m.group(1)) for m in re.finditer(r'\bwarp_frames=(\d+)\b', src)]
if not warp_vals or max(warp_vals) == 0:
    raise SystemExit("expected warp_frames > 0 during gl_waterwarp 1 soak phase")

print(f"soak check OK: inits={inits} shutdowns={shutdowns} max_tile_gamma={max(tile_gamma_vals)} max_shadow_draws={max(shadow_vals)} max_warp_frames={max(warp_vals)} invalid=0")
PY

  [[ -s "$keylog" ]] || die "soak produced empty keylog: $keylog"
  zsh "$ROOT/scripts/check-q2m-shaders.zsh" --keys-only "$keylog"
}

q2pro_running() {
  local hit
  hit=$(ps -axww -o command= 2>/dev/null | awk -v a="$Q2M_BIN/q2pro" -v b="$Q2M_BUILD/q2pro" 'index($0, a) == 1 || index($0, b) == 1' || true)
  [[ -n "$hit" ]]
}

no_game_running() {
  local g
  g=$(ps -axww -o command= 2>/dev/null | grep -i -E '^[a-z]:\\.*\\(quakelive_steam|quake4|quake2)\.exe( |$)' | head -1 || true)
  [[ -n "$g" ]] || g=$(ps -axww -o comm= 2>/dev/null | grep -E '/(q2pro|ezquake[^/]*|ioquakelive[^/]*)$' | head -1 || true)
  [[ -z "$g" ]] || die "a game runs (${g[1,80]}): wait until it ends and retry"
}

display_shape() {
  local keep="$1/baseq2/.display" shape=""
  [[ ! -f "$keep" ]] || shape=$(<"$keep")
  if [[ "$shape" != <->x<-> ]]; then
    shape=$(native_resolution 2>/dev/null || true)
    [[ "$shape" != <->x<-> ]] || print -r -- "$shape" >"$keep"
  elif [[ -n "$(find "$keep" -mtime +0 2>/dev/null || true)" ]]; then
    ( s=$(native_resolution 2>/dev/null || true)
      [[ "$s" != <->x<-> ]] || { print -r -- "$s" >"$keep.new" && mv -f "$keep.new" "$keep"; } ) >/dev/null 2>&1 &!
  fi
  print -r -- "$shape"
}

zoom_sens() {
  if [[ -n "$Q2M_ZOOM_SENS" ]]; then
    print -r -- "$Q2M_ZOOM_SENS"
    return 0
  fi
  zmodload zsh/mathfunc
  local shape=${Q2M_WINDOW:-} w h
  [[ "$shape" == <->x<-> ]] || shape=$(display_shape "$4")
  [[ "$shape" == <->x<-> ]] || shape=16x9
  w=${shape%x*} h=${shape#*x}
  local -F rad=$(( 3.14159265358979323846 / 360.0 ))
  local -F fovy=$(( 2 * atan(480.0 * tan($3 * rad) / 640.0) ))
  local -F fovy0=$(( 2 * atan(h * 1.0 * tan($2 * rad) / w) ))
  printf '%.5f\n' $(( $1 * Q2M_QL_ZOOMSENS * fovy / fovy0 ))
}

saved_value() {
  [[ -f "$1/baseq2/config.cfg" ]] || return 0
  sed -n -E "s/^seta?[[:space:]]+$2[[:space:]]+\"?([^\"[:space:]]*)\"?[[:space:]]*\$/\\1/p" "$1/baseq2/config.cfg" 2>/dev/null | tail -1
}

write_cfg() {
  local home=$1 first=0 sens fov zfov key
  mkdir -p "$home/baseq2"
  [[ -f "$home/baseq2/config.cfg" && "${Q2M_MOUSE:-defaults}" != force ]] || first=1
  sens=$(saved_value "$home" sensitivity)
  fov=$(saved_value "$home" fov)
  if (( first )); then
    sens=$Q2M_SENS fov=$Q2M_FOV
  else
    [[ "$sens" == <->(|.<->) ]] && (( sens > 0 )) || sens=3
    [[ "$fov" == <->(|.<->) ]] && (( fov >= 10 && fov <= 179 )) || fov=90
  fi
  zfov=$Q2M_ZOOM_FOV
  (( fov > zfov )) || zfov=$(printf '%.0f' $(( fov * 75.0 / 110.0 )))
  {
    print -r -- "// written by scripts/q2-metal.zsh before every start, and executed at every start: not to be edited"
    if (( first )); then
      print -r -- "set sensitivity $Q2M_SENS"
      print -r -- "set m_yaw $Q2M_YAW"
      print -r -- "set m_pitch $Q2M_YAW"
      print -r -- "set m_accel 0"
      print -r -- "set m_filter 0"
      print -r -- "set m_autosens 0"
      print -r -- "set fov $Q2M_FOV"
      for key in ${=Q2M_ZOOM_KEY}; do print -r -- "bind $key +qzoom"; done
    fi
    print -r -- 'alias qz_none ""'
    print -r -- "alias qz_in \"set qz_fov \$fov; set qz_sens \$sensitivity; set fov $zfov; set sensitivity $(zoom_sens $sens $fov $zfov "$home"); alias +qzoom qz_none; alias -qzoom qz_out\""
    print -r -- 'alias qz_out "set fov $qz_fov; set sensitivity $qz_sens; alias +qzoom qz_in; alias -qzoom qz_none"'
    print -r -- 'alias +qzoom qz_in'
    print -r -- 'alias -qzoom qz_none'
    print -r -- 'alias menu_savegame "pushmenu savegame"'
    print -r -- 'alias menu_loadgame "pushmenu loadgame"'
    print -r -- 'alias menu_keys "pushmenu keys"'
    print -r -- 'alias menu_startserver "pushmenu startserver"'
    print -r -- 'alias menu_quit ""'
  } >"$home/baseq2/quakeonmac.cfg.new"
  mv -f "$home/baseq2/quakeonmac.cfg.new" "$home/baseq2/quakeonmac.cfg"
}

HUD_FONT_FILES=(conchars.png {num,anum}_{0,1,2,3,4,5,6,7,8,9,minus}.png)

sync_hud_files() {
  local src=$1 dest=$2 file stage=""
  shift 2
  [[ ! -L "$dest" ]] || die "unsafe HUD directory: $dest"
  mkdir -p "$dest"
  for file; do
    [[ ! -L "$dest/$file" && ( ! -e "$dest/$file" || -f "$dest/$file" ) ]] || die "unsafe HUD destination: $dest/$file"
    [[ -s "$src/$file" ]] || die "missing HUD file: $src/$file"
  done
  {
    for file; do
      cmp -s "$src/$file" "$dest/$file" && continue
      [[ -n "$stage" ]] || stage=$(mktemp -d "$dest/.hud.XXXXXXXX")
      copy_in "$src/$file" "$stage/$file"
    done
    [[ -z "$stage" ]] || mv -f "$stage"/* "$dest/"
  } always {
    [[ -z "$stage" ]] || rm -rf "$stage"
  }
}

sync_shared_hud() {
  local root=$1 dest=$2
  [[ ! -L "$dest/sound" ]] || die "unsafe HUD directory: $dest/sound"
  sync_hud_files "$root/sound/weapons" "$dest/sound/weapons" marker.wav
  sync_hud_files "$root/pics" "$dest/pics" ch{1..18}.png marker.png \
    i_{health,jacketarmor,combatarmor,bodyarmor,powerscreen,powershield}.png \
    a_{shells,bullets,grenades,rockets,cells,slugs}.png \
    w_{blaster,shotgun,sshotgun,machinegun,chaingun,glauncher,rlauncher,hyperblaster,railgun,bfg}.png \
    p_{quad,invulnerability,silencer,rebreather,envirosuit}.png inventory.png
}

sync_hud() {
  local root=$1 dest=$2 font src file
  sync_shared_hud "$root" "${dest:h}"
  [[ ! -L "$dest/hudfont" ]] || die "unsafe HUD directory: $dest/hudfont"
  for font in modern q4 cpma tech; do
    src="$root/themes/$font"
    [[ "$font" != modern ]] || src="$root/pics"
    sync_hud_files "$src" "$dest/hudfont/$font" "$HUD_FONT_FILES[@]"
    for file in "$HUD_FONT_FILES[@]"; do
      [[ -f "$dest/$file" && ! -L "$dest/$file" ]] || continue
      if cmp -s "$src/$file" "$dest/$file"; then
        rm -f "$dest/$file"
      fi
    done
  done
}

stage_hud() {
  local font
  sync_shared_hud "$ROOT/assets/q2-hud" "$Q2M_APP_RES/hud"
  sync_hud_files "$ROOT/assets/q2-hud/pics" "$Q2M_APP_RES/hud/pics" "$HUD_FONT_FILES[@]"
  sync_hud_files "$ROOT/assets/q2-hud/themes" "$Q2M_APP_RES/hud/themes" labels.txt
  for font in q4 cpma tech; do
    sync_hud_files "$ROOT/assets/q2-hud/themes/$font" "$Q2M_APP_RES/hud/themes/$font" "$HUD_FONT_FILES[@]"
  done
  [[ ! -f "$Q2M_SRC/src/client/ui/q2pro.menu" ]] || sync_hud_files "$Q2M_SRC/src/client/ui" "$Q2M_APP_RES" q2pro.menu
}

sync_home_hud() {
  local hud="$Q2M_APP_RES/hud"
  [[ -d "$hud/pics" && -d "$hud/themes" && -s "$hud/sound/weapons/marker.wav" ]] || hud="$ROOT/assets/q2-hud"
  sync_hud "$hud" "$Q2M_HOME/baseq2/pics"
  local menu="$Q2M_APP_RES/q2pro.menu"
  [[ -f "$menu" ]] || menu="$Q2M_SRC/src/client/ui/q2pro.menu"
  [[ ! -f "$menu" ]] || sync_hud_files "${menu:h}" "$Q2M_HOME/baseq2" q2pro.menu
}

prepare_home() {
  mkdir -p "$Q2M_HOME/baseq2" "$Q2M_LOG_DIR"
  write_cfg "$Q2M_HOME"
  local cfg="$Q2M_HOME/baseq2/config.cfg"
  [[ -e "$cfg" || -L "$cfg" ]] || write_defaults seed
  sync_home_hud
}

bundle_defaults() {
  case "${Q2M_BUNDLE:-checkout}" in
    checkout)
      BUNDLE_WORK='${APPLAUNCHER_FOLDER}/../../..'
      BUNDLE_ROOT='${Q2M_WORK}/..'
      BUNDLE_DOWNLOADS='${Q2M_WORK}/../downloads'
      BUNDLE_STORE='${Q2M_WORK}/data'
      BUNDLE_HOME='${Q2M_WORK}/home'
      BUNDLE_LOGS='${Q2M_WORK}/../logs'
      BUNDLE_UPDATES='${Q2M_WORK}/../updates'
      BUNDLE_DATA=(
        '${Q2M_STORE}/current'
        '${Q2M_STORE}'
        '${Q2M_WORK}/demo'
        '${Q2M_WORK}/../q2/data/current'
      ) ;;
    shared)
      local dirs
      dirs=("${(@f)$(env -u QOM_ROOT -u QL_WORK -u QL_LOGS -u QL_DOWNLOADS QOM_SHARED=1 HOME='${HOME}' zsh -fc 'source "$1"; print -rl -- "$WORK" "$DOWNLOADS" "$LOGS" "$GAMES_DIR/quake2-metal"' platform "$([[ -f "${${(%):-%x}:A:h}/platform.zsh" ]] && print -r -- "${${(%):-%x}:A:h}/platform.zsh" || print -r -- "$SHARED/scripts/platform.zsh")")}")
      [[ $#dirs == 4 && -z "${(M)dirs:#^\$\{HOME\}/*}" ]] || die "scripts/platform.zsh did not report shared folders"
      BUNDLE_ROOT="$dirs[1]"
      BUNDLE_DOWNLOADS="$dirs[2]"
      BUNDLE_LOGS="$dirs[3]"
      BUNDLE_UPDATES="${dirs[2]:h}/updates"
      BUNDLE_WORK="$dirs[4]"
      BUNDLE_STORE='${Q2M_WORK}/data'
      BUNDLE_HOME='${Q2M_WORK}/home'
      BUNDLE_DATA=(
        '${Q2M_STORE}/current'
        '${Q2M_STORE}'
        '${Q2M_WORK}/demo'
      ) ;;
    *) die "Q2M_BUNDLE must be checkout, shared, or app" ;;
  esac
}

icon_doc_path() {
  if [[ -f "$ROOT/release/AppIcon.icon/icon.json" ]]; then
    print -r -- "$ROOT/release/AppIcon.icon"
  elif [[ -f "$ROOT/release/quake2/AppIcon.icon/icon.json" ]]; then
    print -r -- "$ROOT/release/quake2/AppIcon.icon"
  fi
}

build_firststart() {
  local b="$ROOT/app/build.zsh"
  [[ "$UNAME_S" == Darwin && -z "${Q2M_FIRSTSTART:-}" && -f "$b" ]] || return 0
  no_game_running
  mkdir -p "$Q2M_LOG_DIR"
  say "building first-start window (app)"
  Q2N_SPARKLE="${Q2N_SPARKLE:-${Q2M_SPARKLE:-}}" zsh "$b" >"$Q2M_LOG_DIR/q2-metal-build-firststart.log" 2>&1 || {
    tail -20 "$Q2M_LOG_DIR/q2-metal-build-firststart.log" >&2
    die "first-start window build failed: $Q2M_LOG_DIR/q2-metal-build-firststart.log (Q2M_FIRSTSTART=0 builds the bundle without it)"
  }
}

cache_firststart() {
  [[ ! -x "$cached/FirstStart" ]] || return 0
  build_firststart
  local built="$ROOT/app/.build"
  cp "$built/FirstStart" "$stage/"
  ditto "$built/Resources" "$stage/Resources"
  ditto "$built/Frameworks" "$stage/Frameworks"
  source "$SHARED/scripts/sparkle.zsh"
  cp "$SHARED/.cache/sparkle-$SPARKLE_VERSION/LICENSE" "$stage/Sparkle-LICENSE"
  mv "$stage" "$cached"
}

firststart_dir() {
  local d=""
  if (( ${+Q2M_FIRSTSTART} )); then
    d="$Q2M_FIRSTSTART"
  else
    d="$ROOT/app/.build"
  fi
  [[ -n "$d" && "$d" != 0 && -x "$d/FirstStart" ]] && print -r -- "$d"
}

put_firststart() {
  local app="${1:-$Q2M_APP}" from f here="${${(%):-%x}:A:h}"
  local bin="$app/Contents/MacOS" res="$app/Contents/Resources"
  from=$(firststart_dir) || {
    if [[ -d "$app" ]]; then
      rm -rf "$bin/FirstStart" "$app/Contents/Frameworks" "$res/Fonts" "$res/Art" "$res/scripts" "$res/first-start.conf"
    fi
    return 1
  }
  rm -rf "$bin/FirstStart" "$app/Contents/Frameworks" "$res/Fonts" "$res/Art" "$res/scripts" "$res/first-start.conf"
  mkdir -p "$bin" "$res/Fonts" "$res/Art" "$res/scripts"
  cp -f "$from/FirstStart" "$bin/FirstStart" || die "first-start window failed to copy from $from"
  chmod +x "$bin/FirstStart"
  for f in "$from"/Resources/Fonts/*(N.); do cp -f "$f" "$res/Fonts/"; done
  for f in q2-background.jpg q2-logo.png; do
    [[ ! -f "$from/Resources/Art/$f" ]] || cp -f "$from/Resources/Art/$f" "$res/Art/$f"
  done
  cp -p "$here/q2-metal.zsh" "$res/scripts/q2-metal.zsh" || die "scripts/q2-metal.zsh failed to copy into the bundle"
  for f in common.zsh platform.zsh; do
    local ssrc="$here/$f"; [[ -f "$ssrc" ]] || ssrc="$SHARED/scripts/$f"
    cp -p "$ssrc" "$res/scripts/$f" || die "scripts/$f failed to copy into the bundle"
  done
  print -rl -- "game=quake2-native" "script=scripts/q2-metal.zsh" >"$res/first-start.conf"
}

put_sparkle() {
  local fw="$Q2M_APP/Contents/Frameworks/Sparkle.framework" dir from="" f
  local bin="$Q2M_BIN"
  SPARKLE_LICENSE=""
  rm -rf "$Q2M_APP/Contents/Frameworks"
  [[ -n "$(otool -L "$bin/FirstStart" 2>/dev/null | grep 'Sparkle.framework' || true)" || -n "${Q2M_FEED_URL:-}" ]] || return 0
  if [[ -n "${Q2M_SPARKLE:-}" ]]; then
    from="$Q2M_SPARKLE/Sparkle.framework" SPARKLE_LICENSE="$Q2M_SPARKLE/LICENSE"
  elif [[ -n "${Q2N_SPARKLE:-}" ]]; then
    from="$Q2N_SPARKLE/Sparkle.framework" SPARKLE_LICENSE="$Q2N_SPARKLE/LICENSE"
  elif dir=$(firststart_dir) && [[ -d "$dir/Frameworks/Sparkle.framework" ]]; then
    from="$dir/Frameworks/Sparkle.framework"
    local -a sp_lics=("$dir"/Sparkle-LICENSE(N) "$SHARED"/.cache/sparkle-*/LICENSE(N[1]))
    (( $#sp_lics )) || sp_lics=("$Q2M_WORK"/cache/sparkle-*/LICENSE(N[1]))
    (( $#sp_lics )) && SPARKLE_LICENSE="$sp_lics[1]"
  elif [[ -f "$SHARED/scripts/sparkle.zsh" ]]; then
    source "$SHARED/scripts/sparkle.zsh"
    local cache="$Q2M_WORK/cache"
    [[ ! -d "$ROOT/app" ]] || cache="$SHARED/.cache"
    dir=$(sparkle_dir "$cache") || die "Sparkle is not available"
    from="$dir/Sparkle.framework" SPARKLE_LICENSE="$dir/LICENSE"
  fi
  [[ -d "$from" ]] || die "Sparkle.framework not found (Q2M_SPARKLE, Q2N_SPARKLE, FirstStart build, or scripts/release/sparkle.zsh)"
  mkdir -p "$Q2M_APP/Contents/Frameworks"
  ditto "$from" "$fw" || die "Sparkle.framework failed to copy"
  rm -rf "$fw/XPCServices" "$fw/Versions/B/XPCServices"
  if [[ -f "$bin/FirstStart" ]]; then
    [[ -n "$(otool -l "$bin/FirstStart" | grep '@executable_path/../Frameworks' || true)" ]] ||
      install_name_tool -add_rpath @executable_path/../Frameworks "$bin/FirstStart" || die "FirstStart failed adding @executable_path/../Frameworks rpath"
  fi
  for f in "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" "$fw"; do
    sign_item "$f" >/dev/null 2>&1 || die "codesign failed for $f"
  done
}

put_licenses() {
  local res="$Q2M_APP_RES" sdl="$Q2M_SDL"
  [[ -f "$sdl/LICENSE.txt" ]] || sdl="$Q2M_WORK/src/SDL2-$SDL2_VERSION"
  local to="$res/Licenses" f
  rm -rf "$to"; mkdir -p "$to"
  [[ ! -f "$Q2M_SRC/LICENSE" ]] || cp "$Q2M_SRC/LICENSE" "$to/Q2PRO-GPL-2.0.txt"
  [[ ! -f "$sdl/LICENSE.txt" ]] || cp "$sdl/LICENSE.txt" "$to/SDL2-LICENSE.txt"
  [[ "$UNAME_S" != Darwin ]] || cp "$Q2M_OPENAL/COPYING" "$to/OpenAL-Soft-LGPL.txt"
  for f in "$Q2M_SRC"/subprojects/zlib-ng-*/LICENSE.md(N[1]) "$Q2M_BUILD"/subprojects/zlib-ng-*/LICENSE.md(N[1]); do
    cp "$f" "$to/zlib-ng-LICENSE.md"
    break
  done
  for f in "$Q2M_SRC"/subprojects/libpng-*/LICENSE(N[1]) "$Q2M_BUILD"/subprojects/libpng-*/LICENSE(N[1]); do
    cp "$f" "$to/libpng-LICENSE.txt"
    break
  done
  [[ ! -f "$SHARED/applauncher/LICENSE" ]] || cp "$SHARED/applauncher/LICENSE" "$to/applauncher-LGPL-2.1.txt"
  [[ -z "${SPARKLE_LICENSE:-}" || ! -f "$SPARKLE_LICENSE" ]] || cp "$SPARKLE_LICENSE" "$to/Sparkle-LICENSE.txt"
  cp "$SHARED/kit/Resources/Fonts/BarlowCondensed-OFL.txt" "$to/"
  cp "$ROOT/assets/q2-hud/fonts"/{ChakraPetch,RussoOne,Rajdhani}-OFL.txt "$to/"
  cp "$ROOT/assets/q2-hud/fonts/OFL.txt" "$to/NotoSansMono-OFL.txt"
  {
    print -r -- "What is in this app, and under which licence"
    print -r -- ""
    print -r -- "Contents/MacOS/q2pro, Contents/MacOS/baseq2/game*.dylib, Contents/Resources/q2pro.metallib"
    print -r -- "  Q2PRO ($Q2PRO_URL) at commit $Q2PRO_COMMIT, with patches/q2pro-metal and q2mtl (native Metal 3.1 backend)."
    print -r -- "  GNU General Public License, version 2 or later: Q2PRO-GPL-2.0.txt."
    print -r -- "  Statically linked SDL2 $SDL2_VERSION (Metal-only): SDL2-LICENSE.txt."
    [[ "$UNAME_S" != Darwin ]] || print -r -- "Contents/Frameworks/libopenal.1.dylib: OpenAL Soft $OPENAL_VERSION (OpenAL-Soft-LGPL.txt, source $OPENAL_URL)."
    [[ ! -f "$to/zlib-ng-LICENSE.md" ]] || print -r -- "  Statically linked zlib-ng: zlib-ng-LICENSE.md."
    [[ ! -f "$to/libpng-LICENSE.txt" ]] || print -r -- "  Statically linked libpng: libpng-LICENSE.txt."
    [[ ! -f "$to/applauncher-LGPL-2.1.txt" ]] || print -r -- "Contents/MacOS/launch: applauncher (GNU Lesser General Public License, version 2.1 or later: applauncher-LGPL-2.1.txt)."
    print -r -- "HUD and setup fonts under SIL OFL 1.1 (BarlowCondensed-OFL.txt, NotoSansMono-OFL.txt, ChakraPetch-OFL.txt, RussoOne-OFL.txt, Rajdhani-OFL.txt)."
    [[ ! -d "$Q2M_APP/Contents/Frameworks/Sparkle.framework" ]] || print -r -- "Contents/Frameworks/Sparkle.framework: Sparkle (Sparkle-LICENSE.txt)."
  } >"$to/README.txt"
}

put_icon() {
  [[ "$UNAME_S" == Darwin ]] || return 0
  local doc out="$Q2M_BUILD/icon"
  doc=$(icon_doc_path)
  if [[ -z "$doc" ]]; then
    (( Q2M_RELEASE )) && die "the app has no icon document (release/AppIcon.icon)"
    say "warning: no icon document at release/AppIcon.icon; skipping icon compilation"
    return 0
  fi
  if ! xcrun -f actool >/dev/null 2>&1; then
    (( Q2M_RELEASE )) && die "the app requires xcrun actool to compile $doc"
    say "warning: xcrun actool is unavailable; skipping icon compilation"
    return 0
  fi
  mkdir -p "$Q2M_LOG_DIR"
  rm -rf "$out"; mkdir -p "$out"
  if ! xcrun actool "$doc" --compile "$out" --platform macosx --minimum-deployment-target 15.0 \
    --app-icon AppIcon --output-partial-info-plist "$out/partial.plist" >"$Q2M_LOG_DIR/q2-metal-build-icon.log" 2>&1 || \
    [[ ! -f "$out/Assets.car" || ! -f "$out/AppIcon.icns" ]]; then
    cat "$Q2M_LOG_DIR/q2-metal-build-icon.log" >&2
    (( Q2M_RELEASE )) && die "the app has no icon ($doc did not compile)"
    say "warning: $doc did not compile; continuing without icon"
    return 0
  fi
  mkdir -p "$Q2M_APP_RES"
  cp -f "$out/Assets.car" "$out/AppIcon.icns" "$Q2M_APP_RES/"
}

write_bundle() {
  [[ "$Q2M_FPS" == <-> ]] || die "Q2M_FPS must be a non-negative integer: $Q2M_FPS"
  [[ -f "$SHARED/applauncher/applauncher.c" ]] || die "missing $SHARED/applauncher/applauncher.c"
  local window=0
  bundle_defaults
  mkdir -p "$Q2M_BIN" "$Q2M_APP_RES"
  stage_hud
  ! put_firststart "$Q2M_APP" || window=1

  local minimum="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
  if (( window )) && [[ "$minimum" == <->.<-> ]] && (( minimum < 15.0 )); then minimum=15.0; fi
  local short="${Q2PRO_REV}-dev" number="${Q2PRO_COMMIT[1,8]}" more=""
  if (( Q2M_RELEASE )); then
    short="$Q2M_APP_VERSION" number="$Q2M_APP_VERSION"
    more+="  <key>CFBundleDevelopmentRegion</key><string>en</string>"$'\n'
    more+="  <key>LSArchitecturePriority</key><array><string>arm64</string></array>"$'\n'
    more+="  <key>NSHumanReadableCopyright</key><string>Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake II is a trademark of id Software LLC. Built from Q2PRO (GPL-2.0) and q2mtl.</string>"$'\n'
  fi
  if [[ -f "$Q2M_APP_RES/AppIcon.icns" ]]; then
    more+="  <key>CFBundleIconFile</key><string>AppIcon</string>"$'\n'
  fi
  if [[ -f "$Q2M_APP_RES/Assets.car" ]]; then
    more+="  <key>CFBundleIconName</key><string>AppIcon</string>"$'\n'
  fi
  if [[ -n "${Q2M_FEED_URL:-}" ]]; then
    (( window )) || die "Q2M_FEED_URL needs a first-start window (Q2M_FIRSTSTART) to check and offer updates"
    [[ "${Q2M_ED_PUBLIC_KEY:-}" == [A-Za-z0-9+/=]## ]] || die "Q2M_FEED_URL needs Q2M_ED_PUBLIC_KEY (Sparkle public key)"
    [[ "$Q2M_FEED_URL" == https://[A-Za-z0-9._~/-]## ]] || die "Q2M_FEED_URL is not an https address: $Q2M_FEED_URL"
    more+="  <key>SUFeedURL</key><string>$Q2M_FEED_URL</string>"$'\n'"  <key>SUPublicEDKey</key><string>$Q2M_ED_PUBLIC_KEY</string>"$'\n'
    more+="  <key>SUEnableAutomaticChecks</key><false/>"$'\n'"  <key>SUVerifyUpdateBeforeExtraction</key><true/>"$'\n'
    more+="  <key>SUAllowsAutomaticUpdates</key><false/>"$'\n'"  <key>SUAutomaticallyUpdate</key><false/>"$'\n'
  fi
  cat >"$Q2M_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$Q2M_BUNDLE_NAME</string>
  <key>CFBundleDisplayName</key><string>$Q2M_BUNDLE_NAME</string>
  <key>CFBundleIdentifier</key><string>$Q2M_BUNDLE_ID</string>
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
    plutil -lint -s "$Q2M_APP/Contents/Info.plist" || die "$Q2M_APP/Contents/Info.plist is not a valid plist"
  fi
  printf 'APPL????' >"$Q2M_APP/Contents/PkgInfo"

  prefix_map_flags
  cc -O2 ${=LAUNCHER_ARCH} -Wall -Wextra "${PFX_FLAGS[@]}" -o "$Q2M_BIN/launch" "$SHARED/applauncher/applauncher.c" ||
    die "failed compiling applauncher into $Q2M_BIN/launch"

  launcher_conf "$window" >"$Q2M_APP_RES/launcher.conf"
  if [[ "${Q2M_BUNDLE:-checkout}" == checkout ]]; then
    prepare_home
  fi
}

launcher_conf() {
  local window=$1
  {
    print -r -- "# written by scripts/q2-metal.zsh"
    print -r -- "run q2pro"
    print -r -- "env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
    print -r -- "env Q2M_PRESENT=async"
    print -r -- "env Q2M_ONE_ON_ITS_WAY=1"
    print -r -- "env Q2M_FPS=$Q2M_FPS"
    print -r -- "env Q2M_WORK=$BUNDLE_WORK"
    print -r -- "env QL_WORK=$BUNDLE_ROOT"
    print -r -- "env QL_DOWNLOADS=$BUNDLE_DOWNLOADS"
    print -r -- "env Q2M_STORE=$BUNDLE_STORE"
    print -r -- "env Q2M_HOME=$BUNDLE_HOME"
    print -r -- "env QOM_LOGS=$BUNDLE_LOGS"
    print -r -- 'env Q2M_APP=${APPLAUNCHER_FOLDER}/../..'
    print -r -- 'log ${QOM_LOGS}/q2-metal.log'
    if (( window )); then
      print -r -- "window FirstStart"
      print -r -- 'before ${APPLAUNCHER_FOLDER}/../Resources/scripts/q2-metal.zsh|sync-hud'
      print -r -- "env APPLAUNCHER_WINDOW=1"
    fi
    if (( window )) && [[ -n "${Q2M_FEED_URL:-}" ]] && grep -q '"window-if"' "$SHARED/applauncher/applauncher.c"; then
      print -r -- "env QOM_UPDATE_AVAILABLE=$BUNDLE_UPDATES/quake2-native.available"
      print -r -- 'window-if ${QOM_UPDATE_AVAILABLE}'
      print -r -- "daily $BUNDLE_UPDATES/quake2-native.checked|FirstStart --check-updates"
      print -r -- "before \${APPLAUNCHER_FOLDER}/../Resources/scripts/q2-metal.zsh|daily-check|$BUNDLE_UPDATES/quake2-native.checked|\${APPLAUNCHER_FOLDER}/FirstStart"
    fi
    print -rl -- "arg +set" "arg basedir" "arg-folder-with baseq2/pak0.pak|\${Q2M_DATA:-}|${(j:|:)BUNDLE_DATA}"
    print -rl -- "arg +set" "arg libdir" 'arg ${APPLAUNCHER_FOLDER}'
    print -rl -- "arg +set" "arg homedir" 'arg ${Q2M_HOME}'
    print -rl -- "arg +set" "arg logfile" "arg 1" "arg +set" "arg logfile_flush" "arg 1" "arg +set" "arg logfile_name" "arg console"
    print -rl -- "arg +set" "arg vid_modelist" "arg desktop" "arg +set" "arg vid_fullscreen" "arg 1"
    print -rl -- "arg +set" "arg gl_swapinterval" "arg 0"
    print -rl -- "arg-unless Q2M_FPS_IN_ARGS +set" "arg-unless Q2M_FPS_IN_ARGS r_maxfps" 'arg-unless Q2M_FPS_IN_ARGS ${Q2M_FPS}'
    print -r -- "args-env Q2M_LAUNCH_ARGS"
    print -rl -- "arg +exec" "arg quakeonmac.cfg"
  }
}

launcher_stamp() (
  cd "$ROOT"
  {
    print -rl -- "${Q2M_BUNDLE:-checkout}" "$Q2M_RELEASE" "$Q2M_APP_VERSION" "$Q2M_BUNDLE_NAME" "$Q2M_BUNDLE_ID" \
      "$Q2PRO_COMMIT" "$SDL2_SHA256" "$OPENAL_SHA256" "$MACOSX_DEPLOYMENT_TARGET" "${Q2N_SWIFT6:-1}" \
      "${Q2M_FEED_URL:-}" "${Q2M_ED_PUBLIC_KEY:-}" "$functions[write_bundle]" "$functions[put_icon]" "$functions[put_licenses]"
    launcher_conf 1
    shasum -a 256 app/*.swift(.) app/build.zsh(.) \
      app/Resources/Art/q2-background.jpg(N.) app/Resources/Art/q2-logo.png(N.) \
      ../shared/kit/launcher-sources.list ../shared/kit/Sources/*.swift \
      assets/q2-hud/fonts/*OFL.txt ../shared/kit/Resources/Fonts/*(.) ../shared/applauncher/applauncher*(.) ../shared/applauncher/LICENSE(N) \
      release/AppIcon.icon/**/*(N.) ../shared/scripts/{common,platform,sparkle}.zsh
  } | sha256_of -
)

check_sign_prereqs() {
  if [[ -n "$Q2M_ENTITLEMENTS" && ! -f "$Q2M_ENTITLEMENTS" ]]; then
    die "Q2M_ENTITLEMENTS file not found: $Q2M_ENTITLEMENTS"
  fi
}

sign_item() {
  local target=$1
  local -a args=(--force --sign "$Q2M_SIGN_IDENTITY")
  if [[ "$Q2M_SIGN_IDENTITY" != "-" ]]; then
    check_sign_prereqs
    args+=(--options runtime --timestamp)
    [[ -z "$Q2M_ENTITLEMENTS" ]] || args+=(--entitlements "$Q2M_ENTITLEMENTS")
  fi
  codesign "${args[@]}" "$target"
}

audit_bundle() {
  [[ -d "$Q2M_APP/Contents" ]] || die "bundle missing: $Q2M_APP"
  [[ -x "$Q2M_BIN/launch" && -x "$Q2M_BIN/q2pro" && -f "$Q2M_APP/Contents/Info.plist" && -f "$Q2M_APP_RES/launcher.conf" ]] ||
    die "incomplete bundle in $Q2M_APP"

  if [[ "${Q2M_BUNDLE:-checkout}" == shared ]]; then
    if LC_ALL=C grep -a -E '(^|[=| ])/(Users|private|tmp|var|home)/' \
         "$Q2M_APP/Contents/Info.plist" "$Q2M_APP_RES/launcher.conf" "$Q2M_APP_RES/first-start.conf"(N) >/dev/null 2>&1; then
      die "shared bundle config still names a host-machine path"
    fi
  fi

  local -a host_needles=()
  local raw p
  local -A seen_n=()
  for raw in "${HOME:-}" "$ROOT" "$Q2M_WORK" "${RUNNER_TEMP:-}" "${GITHUB_WORKSPACE:-}"; do
    [[ -n "$raw" ]] || continue
    p="${raw:A}"
    [[ -n "$p" && "$p" != "/" && ${#p} -ge 3 ]] || continue
    if [[ -z "${seen_n[$p]:-}" ]]; then
      seen_n[$p]=1
      host_needles+=(-e "$p")
    fi
  done

  if (( $#host_needles > 0 )); then
    local leaked
    leaked=$(find "$Q2M_APP" -type f -print0 | xargs -0 env LC_ALL=C grep -a -l -F "${host_needles[@]}" 2>/dev/null || true)
    if [[ -n "$leaked" ]]; then
      print -u2 -r -- "FAIL: build-host path leakage inside $Q2M_APP:"
      print -u2 -r -- "$leaked"
      die "bundle contains build-host paths"
    fi
  fi

  local here="${${(%):-%x}:A:h}"
  if [[ -f "$Q2M_BIN/FirstStart" ]]; then
    local s ssrc
    for s in q2-metal.zsh common.zsh platform.zsh; do
      [[ -f "$Q2M_APP_RES/scripts/$s" ]] || die "bundle missing Contents/Resources/scripts/$s"
      ssrc="$here/$s"; [[ -f "$ssrc" ]] || ssrc="$SHARED/scripts/$s"
      cmp -s "$ssrc" "$Q2M_APP_RES/scripts/$s" || die "Contents/Resources/scripts/$s differs from repo scripts/$s"
    done
    [[ -f "$Q2M_APP_RES/first-start.conf" ]] || die "bundle missing Contents/Resources/first-start.conf"
    grep -qxF 'game=quake2-native' "$Q2M_APP_RES/first-start.conf" || die "first-start.conf missing game=quake2-native"
    grep -qxF 'script=scripts/q2-metal.zsh' "$Q2M_APP_RES/first-start.conf" || die "first-start.conf missing script=scripts/q2-metal.zsh"
    grep -qxF 'window FirstStart' "$Q2M_APP_RES/launcher.conf" || die "launcher.conf missing window FirstStart"
    grep -qxF 'env APPLAUNCHER_WINDOW=1' "$Q2M_APP_RES/launcher.conf" || die "launcher.conf missing env APPLAUNCHER_WINDOW=1"
  fi

  if [[ -d "$Q2M_APP/Contents/Frameworks" ]]; then
    local -a xpc=("$Q2M_APP"/Contents/Frameworks/**/XPCServices(N))
    (( $#xpc == 0 )) || die "bundle contains forbidden Sparkle XPCServices: ${xpc[*]}"
  fi

  local -a bins=("$Q2M_BIN/q2pro" "$Q2M_BIN/launch" "$Q2M_BIN"/baseq2/game*.(dylib|so)(N))
  local f dep_start self_id

  if [[ "$UNAME_S" == Darwin ]]; then
    [[ -f "$Q2M_APP_RES/q2pro.metallib" ]] || die "bundle missing Contents/Resources/q2pro.metallib"
    [[ "$(LC_ALL=C head -c 4 "$Q2M_APP_RES/q2pro.metallib")" == "MTLB" ]] ||
      die "bundle q2pro.metallib missing MTLB magic header"

    check_macos_target "$Q2M_APP"
    codesign --verify --deep --strict "$Q2M_APP" || die "codesign verification failed for $Q2M_APP"

    local audio="$Q2M_APP/Contents/Frameworks/libopenal.1.dylib"
    [[ -s "$Q2M_APP_RES/Licenses/OpenAL-Soft-LGPL.txt" ]] || die "missing OpenAL licence"
    audit_openal "$audio"
    bins+=("$audio")
    for f in "${bins[@]}"; do
      [[ "$(lipo -archs "$f")" == "arm64" ]] || die "${f:t} arch is not arm64: $(lipo -archs "$f")"
      if otool -L "$f" | grep -E 'OpenGL(ES)?\.framework|/libGL[^a-z]|/libEGL|/libGLES|MoltenVK|libvulkan|libglmt|SDL2|/opt/homebrew|/usr/local' >&2; then
        die "${f:t} links a forbidden library (above)"
      fi
      dep_start=2
      if [[ "$f" == *.dylib ]]; then
        self_id=$(otool -D "$f" | sed -n '2p')
        [[ "$self_id" == "@rpath/${f:t}" || "$self_id" == "${f:t}" ]] || die "${f:t} unexpected LC_ID_DYLIB: $self_id"
        dep_start=3
      fi
      if otool -L "$f" | tail -n +"$dep_start" | grep -v -E '^[[:space:]]+(/usr/lib/|/System/Library/)' >&2; then
        die "${f:t} links a non-Apple system library (above)"
      fi
      if nm -m "$f" | awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^_/) { print $i; break } }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|glmt|vk[A-Z])' >&2; then
        die "${f:t} has forbidden GL/Vulkan/glmt symbols in nm -m (above)"
      fi
      if nm -u "$f" 2>/dev/null | awk 'NF >= 1 && $NF !~ /:$/ { sym = $NF; sub(/@.*/, "", sym); print sym }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|SDL_GL_|SDL_Vulkan_|glmt|vk[A-Z])' >&2; then
        die "${f:t} has forbidden undefined symbols in nm -u (above)"
      fi
    done

    if [[ -f "$Q2M_BIN/FirstStart" ]]; then
      local fs="$Q2M_BIN/FirstStart"
      [[ "$(lipo -archs "$fs")" == "arm64" ]] || die "FirstStart arch is not arm64: $(lipo -archs "$fs")"
      if otool -L "$fs" | grep -E 'OpenGL(ES)?\.framework|/libGL[^a-z]|/libEGL|/libGLES|MoltenVK|libvulkan|libglmt|SDL2|/opt/homebrew|/usr/local' >&2; then
        die "FirstStart links a forbidden library (above)"
      fi
      if otool -L "$fs" | tail -n +2 | grep -v -E '^[[:space:]]+(/usr/lib/|/System/Library/|@rpath/Sparkle\.framework/)' >&2; then
        die "FirstStart links a non-allowlisted library (above)"
      fi
      if nm -m "$fs" | awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^_/) { print $i; break } }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|glmt|vk[A-Z])' >&2; then
        die "FirstStart has forbidden GL/Vulkan/glmt symbols in nm -m (above)"
      fi
      if nm -u "$fs" 2>/dev/null | awk 'NF >= 1 && $NF !~ /:$/ { sym = $NF; sub(/@.*/, "", sym); print sym }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|SDL_GL_|SDL_Vulkan_|glmt|vk[A-Z])' >&2; then
        die "FirstStart has forbidden undefined symbols in nm -u (above)"
      fi
    fi

    if [[ -d "$Q2M_APP/Contents/Frameworks" ]]; then
      local fwf magic
      while IFS= read -r -d '' fwf; do
        magic=$(od -An -tx1 -N4 "$fwf" 2>/dev/null | tr -d ' \n' || true)
        case "$magic" in
          cffaedfe|cefaedfe|cafebabe|bebafeca)
            codesign --verify --strict "$fwf" >/dev/null 2>&1 || die "unsigned or invalid Mach-O in Frameworks: ${fwf#$Q2M_APP/}" ;;
        esac
      done < <(find "$Q2M_APP/Contents/Frameworks" -type f -print0)
    fi

    if strings "$Q2M_BIN/q2pro" | grep -E '\b(GL_VERSION|glBindTexture|newLibraryWithSource)\b' >&2; then
      die "q2pro contains forbidden GL/runtime-shader strings (above)"
    fi
  else
    for f in "${bins[@]}"; do
      if ldd "$f" 2>/dev/null | grep -E 'OpenGL|libGL|libEGL|libGLES|libvulkan|MoltenVK|glmt|libSDL2' >&2; then
        die "${f:t} links a forbidden library (above)"
      fi
      if nm -u "$f" 2>/dev/null | awk 'NF >= 2 && $NF !~ /:$/ { sym = $NF; sub(/@.*/, "", sym); print sym }' | sort -u | grep -E '^_?(qgl|gl[A-Z]|CGL|NSOpenGL|SDL_GL_|SDL_Vulkan_|glmt|vk[A-Z])' >&2; then
        die "${f:t} has forbidden undefined symbols in nm -u (above)"
      fi
    done
  fi
  say "bundle audit OK: $Q2M_APP (0 host paths, 0 GL/Vulkan/glmt/SDL2 dylib deps)"
}

write_version() {
  local commit short_sha arch_tag
  commit=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || print none)
  short_sha=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown)
  [[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ]] || commit="$commit with changes"
  arch_tag="$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"

  local fw="$Q2M_APP/Contents/Frameworks/Sparkle.framework" sp_ver=""
  if [[ -f "$fw/Resources/Info.plist" ]]; then
    sp_ver=$(python3 -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get("CFBundleShortVersionString", ""))' "$fw/Resources/Info.plist")
  fi
  if [[ -z "$sp_ver" && -f "$SHARED/scripts/sparkle.zsh" ]]; then
    sp_ver=$(sed -n 's/^SPARKLE_VERSION=//p' "$SHARED/scripts/sparkle.zsh" | head -1)
  fi
  {
    print -r -- "q2pro $Q2PRO_COMMIT, SDL2 $SDL2_VERSION, q2mtl $short_sha, built $(date -u '+%F %T UTC') ($arch_tag)"
    print -r -- "commit $commit"
    (( ! Q2M_RELEASE )) || print -r -- "app $Q2M_APP_VERSION"
    [[ ! -d "$fw" ]] || print -r -- "sparkle ${sp_ver:-bundled}"
  } >"$Q2M_APP_RES/VERSION"
}

install_bundle() {
  need_built
  q2pro_running && die "Q2PROMetal is running from $Q2M_BIN: run scripts/q2-metal.zsh stop first"
  mkdir -p "$Q2M_BIN/baseq2" "$Q2M_APP_RES" "$Q2M_LOG_DIR"
  local fast=0 stamp="" marker="$Q2M_APP_RES/.q2m-launcher"
  if [[ "$UNAME_S" == Darwin && "$Q2M_SIGN_IDENTITY" == - &&
        -z "${Q2M_FIRSTSTART:-}${Q2M_SPARKLE:-}${Q2N_SPARKLE:-}${FIRSTSTART_SPARKLE:-}" ]]; then
    bundle_defaults
    stamp=$(launcher_stamp)
    if [[ "${1:-}" == --fast && -x "$Q2M_BIN/FirstStart" && -f "$marker" && "$(<"$marker")" == "$stamp" ]] &&
       launcher_conf 1 | cmp -s - "$Q2M_APP_RES/launcher.conf" && codesign --verify --deep --strict "$Q2M_APP"; then
      fast=1
      say "fast restage: reusing FirstStart"
      stage_hud
      [[ "${Q2M_BUNDLE:-checkout}" != checkout ]] || sync_home_hud
      cp -p "$ROOT/scripts/q2-metal.zsh" "$Q2M_APP_RES/scripts/"
    fi
  fi
  if (( ! fast )); then
    rm -f "$marker" "$Q2M_APP_RES/Assets.car" "$Q2M_APP_RES/AppIcon.icns"
    if [[ -n "$stamp" && "${1:-}" == build && "$Q2M_RELEASE" == 0 ]]; then
      local key cached
      key=$({ print -rl -- "$stamp" "${SDKROOT:-}"; swiftc --version; xcrun --sdk macosx --show-sdk-version; } | sha256_of -)
      cached="$Q2M_CACHE_DIR/deps/firststart-$key"
      [[ -x "$cached/FirstStart" ]] || with_cache_lock "$cached" cache_firststart
      local Q2M_FIRSTSTART="$cached"
    else
      build_firststart
    fi
    put_icon
    write_bundle
  fi

  cp -f "$Q2M_BUILD/q2pro" "$Q2M_BIN/q2pro"
  chmod +x "$Q2M_BIN/q2pro"
  rm -f "$Q2M_BIN/baseq2"/game*.(so|dylib)(N)
  local gl
  for gl in "$Q2M_BUILD/baseq2"/game*.(so|dylib)(N); do
    cp -f "$gl" "$Q2M_BIN/baseq2/${gl:t}"
  done

  if [[ "$UNAME_S" == Darwin ]]; then
    check_sign_prereqs
    [[ -f "$Q2M_BUILD/q2pro.metallib" ]] || die "missing $Q2M_BUILD/q2pro.metallib"
    cp -f "$Q2M_BUILD/q2pro.metallib" "$Q2M_APP_RES/q2pro.metallib"
    local -a inner=("$Q2M_BIN/q2pro" "$Q2M_BIN"/baseq2/game*.dylib(N))
    local f r
    for f in "${inner[@]}"; do
      for r in ${(f)"$(otool -l "$f" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')"}; do
        install_name_tool -delete_rpath "$r" "$f" >/dev/null 2>&1 || die "failed removing rpath $r from ${f:t}"
      done
      strip -S "$f" >/dev/null 2>&1 || die "strip -S failed for ${f:t}"
      sign_item "$f" >/dev/null 2>&1 || die "codesign failed for ${f:t}"
    done
    if (( ! fast )); then
      strip -x "$Q2M_BIN/launch" >/dev/null 2>&1 || die "strip -x failed for launch"
      sign_item "$Q2M_BIN/launch" >/dev/null 2>&1 || die "codesign failed for launch"
      if [[ -f "$Q2M_BIN/FirstStart" ]]; then
        strip -x "$Q2M_BIN/FirstStart" >/dev/null 2>&1 || die "strip -x failed for FirstStart"
        put_sparkle
        sign_item "$Q2M_BIN/FirstStart" >/dev/null 2>&1 || die "codesign failed for FirstStart"
      fi
      put_licenses
      [[ -z "$stamp" ]] || print -r -- "$stamp" >"$marker"
    fi
    local audio="$Q2M_APP/Contents/Frameworks/libopenal.1.dylib"
    mkdir -p "${audio:h}"
    rm -f "$audio"
    cp -L "$Q2M_OPENAL/lib/libopenal.1.dylib" "$audio"
    sign_item "$audio" >/dev/null 2>&1 || die "codesign failed for ${audio:t}"
    write_version
    if (( Q2M_RELEASE )); then
      [[ -f "$Q2M_BIN/FirstStart" ]] || die "release app needs the first-start window (Q2M_FIRSTSTART)"
      [[ -f "$Q2M_APP_RES/Assets.car" && -f "$Q2M_APP_RES/AppIcon.icns" ]] || die "release app has no compiled icon (Assets.car / AppIcon.icns)"
      [[ -z "${Q2M_FEED_URL:-}" || -d "$Q2M_APP/Contents/Frameworks/Sparkle.framework" ]] || die "Q2M_FEED_URL is set, and no Sparkle.framework was staged"
    fi
    sign_item "$Q2M_APP" >"$Q2M_LOG_DIR/q2-metal-codesign.log" 2>&1 || {
      cat "$Q2M_LOG_DIR/q2-metal-codesign.log" >&2
      die "codesign failed for $Q2M_APP"
    }
    audit_bundle
    if (( Q2M_RELEASE )); then
      (
        source "$ROOT/scripts/release/quake2-native.zsh"
        local wrong
        wrong=$(release_check "$Q2M_APP")
        [[ -z "$wrong" ]] || die "$wrong"
        release_verify_signed "$Q2M_APP"
      )
    fi
    local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    touch "$Q2M_APP"
    [[ ! -x "$lsregister" ]] || "$lsregister" -f "$Q2M_APP" >/dev/null 2>&1 || true
  else
    write_version
    put_licenses
    if command -v strip >/dev/null 2>&1; then
      strip --strip-debug "$Q2M_BIN/q2pro" "$Q2M_BIN/launch" "$Q2M_BIN"/baseq2/game*.so(N) 2>/dev/null || true
    fi
    audit_bundle
  fi
  say "installed bundle: $Q2M_APP ($(head -1 "$Q2M_APP_RES/VERSION"))"
}

need_bundle() {
  [[ -x "$Q2M_BIN/launch" && -x "$Q2M_BIN/q2pro" && -f "$Q2M_APP_RES/launcher.conf" ]] ||
    die "Q2PROMetal.app not installed ($Q2M_APP): run scripts/q2-metal.zsh build"
}

game_env() {
  E=(
    "SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
    "Q2M_PRESENT=${Q2M_PRESENT:-async}"
    "Q2M_ONE_ON_ITS_WAY=${Q2M_ONE_ON_ITS_WAY:-1}"
    "Q2M_DATA=$DATA"
    "Q2M_HOME=$Q2M_HOME"
    "QOM_LOGS=$Q2M_LOG_DIR"
    "Q2M_WORK=$Q2M_WORK"
    "Q2M_STORE=$Q2M_STORE"
  )
  local v
  for v in Q2M_PRESENT_LEAD Q2M_STATS Q2M_FLIP_TRACE Q2M_OFFSCREEN Q2M_METALLIB \
           Q2M_MEMORYLESS_DEPTH Q2M_INPLACE_GAMMA Q2M_BINARY_ARCHIVE Q2M_RETINA \
           MTL_HUD_ENABLED MTL_DEBUG_LAYER MTL_SHADER_VALIDATION SDL_VIDEODRIVER SDL_AUDIODRIVER; do
    [[ -z "${(P)v:-}" ]] || E+=("$v=${(P)v}")
  done
}

video_args() {
  A=()
  if [[ "${Q2M_WINDOW:-}" == <->x<-> ]]; then
    A+=(+set vid_fullscreen 0 +set vid_geometry "$Q2M_WINDOW")
  else
    A+=(+set vid_modelist desktop +set vid_fullscreen 1)
  fi
  A+=(+set gl_swapinterval 0 +set r_maxfps "$Q2M_FPS")
}

rotate_logs() {
  mkdir -p "$Q2M_LOG_DIR"
  [[ ! -s "$Q2M_LOG_DIR/q2-metal.log" ]] || mv -f "$Q2M_LOG_DIR/q2-metal.log" "$Q2M_LOG_DIR/q2-metal.log.1"
  : >"$Q2M_LOG_DIR/q2-metal.log"
}

launch_bundle() {
  mac_only
  need_bundle
  need_data
  q2pro_running && die "Q2PROMetal is already running: run scripts/q2-metal.zsh stop"
  prepare_home
  rotate_logs
  game_env
  E+=("APPLAUNCHER_PLAY=1" "Q2M_FPS=$Q2M_FPS" "Q2M_FPS_IN_ARGS=1")
  local -a open_env=()
  local e
  for e in "${E[@]}"; do open_env+=(--env "$e"); done
  ${Q2M_TEST_OPEN:-open} -n -a "$Q2M_APP" "${open_env[@]}" --args "$@" || die "failed to open $Q2M_APP"
}

run_play() {
  unset Q2M_STATS Q2M_FLIP_TRACE Q2M_LAUNCH_ARGS
  video_args
  launch_bundle "${A[@]}" "$@"
  say "Q2PROMetal starting (data=$DATA, fps=$Q2M_FPS, log=$Q2M_LOG_DIR/q2-metal.log)"
}

run_debug() {
  export Q2M_STATS="${Q2M_STATS:-250}"
  export Q2M_FLIP_TRACE="${Q2M_FLIP_TRACE:-$Q2M_LOG_DIR/q2-flip-trace.log}"
  export MTL_HUD_ENABLED="${MTL_HUD_ENABLED:-1}"
  video_args
  launch_bundle "${A[@]}" +set developer 1 "$@"
  say "Q2PROMetal starting in debug (data=$DATA, fps=$Q2M_FPS, MTL_HUD_ENABLED=$MTL_HUD_ENABLED, log=$Q2M_LOG_DIR/q2-metal.log)"
}

stop_game() {
  local -a pids
  pids=($(ps -axww -o pid=,command= 2>/dev/null | awk -v a="$Q2M_BIN/q2pro" -v b="$Q2M_BUILD/q2pro" '{ pid=$1; $1=""; sub(/^ +/, ""); if (index($0, a) == 1 || index($0, b) == 1) print pid }' || true))
  if (( $#pids )); then
    kill "${pids[@]}" 2>/dev/null || true
    say "stopped Q2PROMetal (pids: ${pids[*]})"
  else
    say "Q2PROMetal is not running"
  fi
}

hash_tree() {
  local dir=$1
  [[ -d "$dir" ]] || { print -r -- "missing"; return 0; }
  python3 -I - "$dir" <<'PY'
import hashlib, os, sys
root = sys.argv[1]
h = hashlib.sha256()
for cur, dirs, files in os.walk(root):
    dirs.sort()
    files.sort()
    for name in files:
        full = os.path.join(cur, name)
        rel = os.path.relpath(full, root).encode("utf-8")
        h.update(rel + b"\0")
        if os.path.islink(full):
            h.update(b"L" + os.readlink(full).encode("utf-8") + b"\0")
        else:
            fh = hashlib.sha256()
            with open(full, "rb") as f:
                for chunk in iter(lambda: f.read(65536), b""):
                    fh.update(chunk)
            h.update(b"F" + fh.hexdigest().encode("ascii") + b"\0")
print(h.hexdigest())
PY
}

parse_ab_dir() {
  local out_dir=$1
  python3 -I - "$out_dir" <<'PY'
import json, os, re, statistics, sys

out_dir = sys.argv[1]
meta_path = os.path.join(out_dir, "meta.json")
if not os.path.isfile(meta_path):
    raise SystemExit(f"missing {meta_path}")
meta = json.load(open(meta_path, encoding="utf-8"))

runs = int(meta.get("runs", 0))
arms = meta.get("arms", [])
if runs <= 0 or not arms:
    raise SystemExit("meta.json missing runs or arms")

before_sha = meta.get("glmt_sha256_before")
after_sha = meta.get("glmt_sha256_after")
if "glmt" in arms:
    if not before_sha or not after_sha or before_sha != after_sha:
        raise SystemExit(f"glmt bundle integrity check FAILED: before={before_sha} after={after_sha}")

def fmt_med(vals, suffix="", prec=2):
    if not vals:
        return "n/a"
    med = statistics.median(vals)
    lo, hi = min(vals), max(vals)
    if len(vals) == 1:
        return f"{med:.{prec}f}{suffix}"
    return f"{med:.{prec}f}{suffix} ({lo:.{prec}f}..{hi:.{prec}f})"

def parse_q2m_log(path):
    txt = open(path, errors="replace").read()
    td = re.findall(r"(\d+)\s+frames,\s+([0-9.]+)\s+seconds:\s+([0-9.]+)\s+fps", txt)
    fps = float(td[-1][2]) if td else None
    frames = int(td[-1][0]) if td else None
    frame_p99s = [float(m.group(1)) for m in re.finditer(r"\bframe_p99=([0-9.]+)(?:ms)?\b", txt)]
    gpu_avgs = [float(m.group(1)) for m in re.finditer(r"\bgpu_avg=([0-9.]+)(?:ms)?\b", txt)]
    gpu_p99s = [float(m.group(1)) for m in re.finditer(r"\bgpu_p99=([0-9.]+)(?:ms)?\b", txt)]
    alloc_bytes = [int(m.group(1)) for m in re.finditer(r"\balloc=(\d+)\b", txt)]
    shut = re.findall(r"q2m: shutdown complete[^\n]*", txt)
    errs = []
    if fps is None:
        errs.append("missing_timedemo")
    if not shut:
        errs.append("missing_shutdown")
    else:
        s = shut[-1]
        for key in ("threads", "invalid", "pso_after_frame1"):
            m = re.search(rf"\b{key}=(\d+)\b", s)
            if m and int(m.group(1)) != 0:
                errs.append(f"{key}={m.group(1)}")
    return {
        "frames": frames,
        "fps": fps,
        "frame_p99_ms": statistics.median(frame_p99s) if frame_p99s else None,
        "gpu_avg_ms": statistics.median(gpu_avgs) if gpu_avgs else None,
        "gpu_p99_ms": statistics.median(gpu_p99s) if gpu_p99s else None,
        "alloc_mb": (max(alloc_bytes) / (1024.0 * 1024.0)) if alloc_bytes else None,
        "errors": errs,
    }

def parse_glmt_log(log_path, drv_path):
    txt = open(log_path, errors="replace").read()
    drv = open(drv_path, errors="replace").read() if os.path.isfile(drv_path) else ""
    td = re.findall(r"(\d+)\s+frames,\s+([0-9.]+)\s+seconds:\s+([0-9.]+)\s+fps", txt)
    fps = float(td[-1][2]) if td else None
    frames = int(td[-1][0]) if td else None
    fms = re.findall(r"glmt:\s+frame ms:\s+median\s+([0-9.]+),\s+99%\s+([0-9.]+)", drv)
    errs = []
    if fps is None:
        errs.append("missing_timedemo")
    return {
        "frames": frames,
        "fps": fps,
        "frame_p99_ms": statistics.median(float(x[1]) for x in fms) if fms else None,
        "gpu_avg_ms": None,
        "gpu_p99_ms": None,
        "alloc_mb": None,
        "errors": errs,
    }

summary = {"meta": meta, "arms": {}, "probes": {}}
any_err = False

for arm in arms:
    recs = []
    for r in range(1, runs + 1):
        lp = os.path.join(out_dir, f"run_{r}_{arm}.log")
        if not os.path.isfile(lp):
            recs.append({"run": r, "errors": [f"missing {os.path.basename(lp)}"]})
            continue
        if arm == "q2_metal":
            rec = parse_q2m_log(lp)
        else:
            rec = parse_glmt_log(lp, os.path.join(out_dir, f"run_{r}_{arm}_driver.log"))
        rec["run"] = r
        recs.append(rec)
    err_cnt = sum(len(x.get("errors", [])) for x in recs)
    if err_cnt:
        any_err = True
    def col(k): return [x[k] for x in recs if x.get(k) is not None]
    summary["arms"][arm] = {
        "runs": len(recs),
        "error_count": err_cnt,
        "fps_median": statistics.median(col("fps")) if col("fps") else None,
        "fps_values": col("fps"),
        "frame_p99_ms_median": statistics.median(col("frame_p99_ms")) if col("frame_p99_ms") else None,
        "gpu_avg_ms_median": statistics.median(col("gpu_avg_ms")) if col("gpu_avg_ms") else None,
        "gpu_p99_ms_median": statistics.median(col("gpu_p99_ms")) if col("gpu_p99_ms") else None,
        "alloc_mb_median": statistics.median(col("alloc_mb")) if col("alloc_mb") else None,
        "per_run": recs,
    }

def read_alloc_mb(path):
    if not os.path.isfile(path):
        return None
    txt = open(path, errors="replace").read()
    vals = [int(m.group(1)) for m in re.finditer(r"q2m: init complete[^\n]*\balloc=(\d+)\b", txt)]
    if not vals:
        vals = [int(m.group(1)) for m in re.finditer(r"\balloc=(\d+)\b", txt)]
    return (max(vals) / (1024.0 * 1024.0)) if vals else None

mem0 = read_alloc_mb(os.path.join(out_dir, "probe_memoryless_0.log"))
mem1 = read_alloc_mb(os.path.join(out_dir, "probe_memoryless_1.log"))
if mem0 is not None and mem1 is not None:
    summary["probes"]["memoryless_depth"] = {
        "private_mb": round(mem0, 2),
        "memoryless_mb": round(mem1, 2),
        "saved_mb": round(mem0 - mem1, 2),
    }

def read_pso_core(path):
    if not os.path.isfile(path):
        return None
    txt = open(path, errors="replace").read()
    m = re.search(r"q2m: pso core=(\d+) ms=([0-9.]+)[^\n]*\barchive=(\S+)", txt)
    if not m:
        return None
    return {"core": int(m.group(1)), "ms": float(m.group(2)), "archive": m.group(3)}

arch_off = read_pso_core(os.path.join(out_dir, "probe_archive_off.log"))
arch_cold = read_pso_core(os.path.join(out_dir, "probe_archive_cold.log"))
arch_warm = read_pso_core(os.path.join(out_dir, "probe_archive_warm.log"))
if arch_off or arch_cold or arch_warm:
    summary["probes"]["binary_archive"] = {
        "off": arch_off,
        "cold": arch_cold,
        "warm": arch_warm,
    }

with open(os.path.join(out_dir, "summary.json"), "w", encoding="utf-8") as f:
    json.dump(summary, f, indent=2)

print(f"=== Q2PRO 4K Off-Screen A/B ({meta.get('demo')}, {meta.get('size')}, {runs} interleaved rounds) ===")
print(f"{'Arm':12s} {'FPS (med, range)':24s} {'Frame p99':12s} {'GPU avg':12s} {'GPU p99':12s} {'Metal MB':12s} {'Err':4s}")
print("-" * 92)
for arm in arms:
    a = summary["arms"][arm]
    fps_s = fmt_med(a["fps_values"], "", 1)
    fp99_s = f"{a['frame_p99_ms_median']:.2f}ms" if a["frame_p99_ms_median"] is not None else "n/a"
    gavg_s = f"{a['gpu_avg_ms_median']:.2f}ms" if a["gpu_avg_ms_median"] is not None else "n/a"
    gp99_s = f"{a['gpu_p99_ms_median']:.2f}ms" if a["gpu_p99_ms_median"] is not None else "n/a"
    mem_s = f"{a['alloc_mb_median']:.1f}MB" if a["alloc_mb_median"] is not None else "n/a"
    print(f"{arm:12s} {fps_s:24s} {fp99_s:12s} {gavg_s:12s} {gp99_s:12s} {mem_s:12s} {a['error_count']:<4d}")

if "memoryless_depth" in summary["probes"]:
    md = summary["probes"]["memoryless_depth"]
    print(f"Memoryless depth: private={md['private_mb']:.2f} MB -> memoryless={md['memoryless_mb']:.2f} MB (saved {md['saved_mb']:+.2f} MB)")
if "binary_archive" in summary["probes"]:
    ba = summary["probes"]["binary_archive"]
    parts = []
    for k in ("off", "cold", "warm"):
        if ba.get(k):
            parts.append(f"{k}={ba[k]['ms']:.2f}ms(archive={ba[k]['archive']})")
    print("Binary archive PSO core: " + ", ".join(parts))
if before_sha:
    print(f"glmt Q2PRO.app SHA-256 unchanged: {before_sha}")

if any_err:
    raise SystemExit("A/B benchmark had errors (see summary.json)")
PY
}

run_ab() {
  local demo="q2demo1" size="3840x2160" runs=5 glmt_app="$WORK/q2/Q2PRO.app" out_dir="" parse_dir=""
  while (( $# )); do
    case "$1" in
      --demo) demo="${2:?--demo requires a value}"; shift 2 ;;
      --size) size="${2:?--size requires a value}"; shift 2 ;;
      --runs) runs="${2:?--runs requires a value}"; shift 2 ;;
      --glmt-app) glmt_app="${2:?--glmt-app requires a value}"; shift 2 ;;
      --out) out_dir="${2:?--out requires a value}"; shift 2 ;;
      --parse-dir) parse_dir="${2:?--parse-dir requires a value}"; shift 2 ;;
      *) die "unknown ab option: $1" ;;
    esac
  done

  if [[ -n "$parse_dir" ]]; then
    parse_ab_dir "$parse_dir"
    return 0
  fi

  mac_only
  need_bundle
  need_data
  no_game_running

  [[ -x "$glmt_app/Contents/MacOS/q2pro" && -f "$glmt_app/Contents/MacOS/libglmt.dylib" ]] ||
    die "untouched glmt bundle not found at $glmt_app (pass --glmt-app <path>)"

  local lock_held=0
  if [[ "$Q2M_BUILD_LOCK" != 0 ]]; then
    mkdir "$Q2M_BUILD_LOCK" 2>/dev/null || die "another build/benchmark holds $Q2M_BUILD_LOCK"
    lock_held=1
  fi
  cleanup_ab_lock() { (( lock_held )) && rmdir "$Q2M_BUILD_LOCK" 2>/dev/null || true; lock_held=0; }
  trap cleanup_ab_lock EXIT
  trap 'cleanup_ab_lock; exit 130' INT
  trap 'cleanup_ab_lock; exit 143' TERM

  out_dir="${out_dir:-$Q2M_WORK/ab-$(date '+%Y%m%d-%H%M%S')}"
  mkdir -p "$out_dir"

  local sha_before sha_after
  sha_before="$(hash_tree "$glmt_app")"
  say "4K A/B: demo=$demo size=$size runs=$runs glmt=$glmt_app (sha256=$sha_before)"

  _ab_run_q2m() {
    local r=$1 log="$out_dir/run_${r}_q2_metal.log" rhome="$out_dir/run_${r}_q2_metal_home"
    mkdir -p "$rhome/baseq2"
    cp -f "$Q2M_APP_RES/q2pro.menu" "$rhome/baseq2/q2pro.menu" 2>/dev/null || true
    (
      cd "$rhome"
      exec env SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy Q2M_OFFSCREEN=1 Q2M_STATS=100 \
        Q2M_METALLIB="$Q2M_APP_RES/q2pro.metallib" \
        "$Q2M_BIN/q2pro" +set basedir "$DATA" +set libdir "$Q2M_BIN" +set homedir "$rhome" \
        +set logfile 1 +set logfile_flush 1 +set logfile_name console \
        +set vid_fullscreen 0 +set vid_geometry "$size" +set gl_swapinterval 0 +set r_maxfps 0 \
        +set timedemo 1 +set nextserver quit +demo "$demo" </dev/null >"$log" 2>&1
    ) || true
    [[ ! -s "$rhome/baseq2/logs/console.log" ]] || cat "$rhome/baseq2/logs/console.log" >>"$log"
  }

  _ab_run_glmt() {
    local r=$1 log="$out_dir/run_${r}_glmt.log" drv="$out_dir/run_${r}_glmt_driver.log" rhome="$out_dir/run_${r}_glmt_home"
    mkdir -p "$rhome/baseq2"
    cp -f "$glmt_app/Contents/Resources/q2pro.menu" "$rhome/baseq2/q2pro.menu" 2>/dev/null || true
    (
      cd "$rhome"
      exec env SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy GLMT_SDL_OFFSCREEN=1 GLMT_PRESENT=async \
        GLMT_STATS=100 GLMT_LOG="$drv" \
        "$glmt_app/Contents/MacOS/q2pro" +set basedir "$DATA" +set libdir "$glmt_app/Contents/MacOS" +set homedir "$rhome" \
        +set logfile 1 +set logfile_flush 1 +set logfile_name console \
        +set vid_fullscreen 0 +set vid_geometry "$size" +set gl_swapinterval 0 +set r_maxfps 0 \
        +set timedemo 1 +set nextserver quit +demo "$demo" </dev/null >"$log" 2>&1
    ) || true
    [[ ! -s "$rhome/baseq2/logs/console.log" ]] || cat "$rhome/baseq2/logs/console.log" >>"$log"
  }

  local r
  for (( r = 1; r <= runs; r++ )); do
    no_game_running
    say "A/B round $r/$runs"
    if (( r % 2 == 1 )); then
      _ab_run_q2m "$r"
      _ab_run_glmt "$r"
    else
      _ab_run_glmt "$r"
      _ab_run_q2m "$r"
    fi
  done

  _ab_probe() {
    local label=$1; shift
    local plog="$out_dir/probe_${label}.log" phome="$out_dir/probe_${label}_home"
    mkdir -p "$phome/baseq2"
    (
      cd "$phome"
      exec env SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy Q2M_OFFSCREEN=1 Q2M_STATS=10 \
        Q2M_METALLIB="$Q2M_APP_RES/q2pro.metallib" "$@" \
        "$Q2M_BIN/q2pro" +set basedir "$DATA" +set libdir "$Q2M_BIN" +set homedir "$phome" \
        +set logfile 1 +set logfile_flush 1 +set logfile_name console \
        +set vid_fullscreen 0 +set vid_geometry "$size" +set gl_swapinterval 0 +set r_maxfps 0 \
        +wait 10 +quit </dev/null >"$plog" 2>&1
    ) || true
    [[ ! -s "$phome/baseq2/logs/console.log" ]] || cat "$phome/baseq2/logs/console.log" >>"$plog"
  }

  local arc_home="$out_dir/archive_cache_home"
  rm -rf "$arc_home"
  mkdir -p "$arc_home"
  say "probing Q2M_MEMORYLESS_DEPTH=0/1 and Q2M_BINARY_ARCHIVE=0/1 ($size)"
  _ab_probe memoryless_0 Q2M_MEMORYLESS_DEPTH=0 Q2M_BINARY_ARCHIVE=0
  _ab_probe memoryless_1 Q2M_MEMORYLESS_DEPTH=1 Q2M_BINARY_ARCHIVE=0
  _ab_probe archive_off HOME="$arc_home" Q2M_BINARY_ARCHIVE=0
  _ab_probe archive_cold HOME="$arc_home" Q2M_BINARY_ARCHIVE=1
  _ab_probe archive_warm HOME="$arc_home" Q2M_BINARY_ARCHIVE=1

  sha_after="$(hash_tree "$glmt_app")"
  python3 -I - "$out_dir/meta.json" "$demo" "$size" "$runs" "$sha_before" "$sha_after" <<'PY'
import json, sys
path, demo, size, runs, sb, sa = sys.argv[1:7]
json.dump({
    "demo": demo,
    "size": size,
    "runs": int(runs),
    "arms": ["q2_metal", "glmt"],
    "glmt_sha256_before": sb,
    "glmt_sha256_after": sa,
}, open(path, "w", encoding="utf-8"), indent=2)
PY

  cleanup_ab_lock
  trap - EXIT INT TERM
  parse_ab_dir "$out_dir"
}

dir_has_temp_files() {
  local d=$1 f
  [[ -d "$d" ]] || return 1
  for f in "$d"/*.(#i)(part|tmp|download|downloading)(N.); do
    return 0
  done
  return 1
}

baseq2_has_temp_files() {
  local root=$1 bdir=${2:-} sub
  dir_has_temp_files "$root" && return 0
  if [[ -n "$bdir" ]]; then
    dir_has_temp_files "$bdir" && return 0
  else
    for sub in "$root"/(#i)baseq2(N/); do
      dir_has_temp_files "$sub" && return 0
    done
  fi
  return 1
}

find_baseq2() {
  local p=${1%/} f
  if [[ -f "$p" && "${(L)p:t}" == pak0.pak ]]; then
    print -r -- "${p:h:A}"
    return 0
  fi
  [[ -d "$p" ]] || return 0
  for f in \
    "$p"/(#i)pak0.pak(N.) \
    "$p"/(#i)baseq2/(#i)pak0.pak(N.) \
    "$p"/(#i)install/(#i)data/(#i)baseq2/(#i)pak0.pak(N.); do
    print -r -- "${f:h:A}"
    return 0
  done
  return 0
}

origin_dir_from_baseq2() {
  local d=${1:A}
  if [[ "${(L)d:t}" == baseq2 ]]; then
    print -r -- "${d:h}"
  else
    print -r -- "$d"
  fi
}

source_label_for_path() {
  local p=${1:-} fallback=${2:-Existing Quake II folder} rest=""
  case "$p" in
    */CrossOver/Bottles/*)
      rest=${p#*/CrossOver/Bottles/}
      rest=${rest%%/*}
      [[ -n "$rest" ]] && print -r -- "CrossOver ($rest)" || print -r -- "CrossOver" ;;
    "$WORK/q2/data"/*)
      print -r -- "Quake II on Mac" ;;
    *"/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/"*|*"/Steam/steamapps/"*)
      if [[ "$p" == *"/drive_c/"* ]]; then
        print -r -- "Steam (Quakes on Mac bottle)"
      else
        print -r -- "Steam (macOS)"
      fi ;;
    *)
      print -r -- "$fallback" ;;
  esac
}

count_valid_base_paks() {
  local d=${1:-} i n=0
  [[ -n "$d" && -d "$d/baseq2" ]] || { print 0; return 0; }
  for (( i = 0; i <= 2; i++ )); do
    pak_complete "$d/baseq2/pak${i}.pak" && n=$((n + 1))
  done
  print -r -- "$n"
}

probe_extra_dir() {
  local root=$1 id=$2 edir="" f sz mt all_ok=1
  local -a sub=() paks=() p0=()
  EXTRA_STATE=absent EXTRA_DIR="" EXTRA_BYTES=0 EXTRA_MTIME=0
  [[ -n "$root" && -d "$root" ]] || return 0
  sub=("$root"/(#i)$id(N/[1]))
  (( $#sub )) || return 0
  edir="${sub[1]:A}"
  EXTRA_DIR="$edir"
  p0=("$edir"/(#i)pak0.pak(N.[1]))
  paks=("$edir"/(#i)pak[0-9].pak(N.))
  for f in "${paks[@]}"; do
    sz=$(file_size "$f")
    EXTRA_BYTES=$((EXTRA_BYTES + sz))
    mt=$(file_mtime "$f")
    (( mt <= EXTRA_MTIME )) || EXTRA_MTIME=$mt
    pak_complete "$f" || all_ok=0
  done
  if (( $#p0 && all_ok )) && ! dir_has_temp_files "$edir"; then
    EXTRA_STATE=complete
  elif (( $#paks > 0 )) || dir_has_temp_files "$edir"; then
    EXTRA_STATE=pending
  fi
  return 0
}

list_complete_extras() {
  local root=${1:-} e
  local -a out=()
  local EXTRA_STATE EXTRA_DIR EXTRA_BYTES EXTRA_MTIME
  [[ -n "$root" && -d "$root" ]] || return 0
  for e in "${Q2M_EXTRAS[@]}"; do
    probe_extra_dir "$root" "$e"
    [[ "$EXTRA_STATE" != complete ]] || out+=("$e")
  done
  print -r -- "${(j: :)out}"
}

probe_base_paks() {
  local dir=$1 require_full=${2:-1} i f sz mt expected
  local -a match=()
  PROBED_VALID=0
  PROBED_PRESENT=0
  PROBED_INVALID=0
  PROBED_BYTES=0
  PROBED_MTIME=0
  PROBED_FIRST_BAD=""
  PROBED_UNREADABLE=""
  [[ -n "$dir" && -d "$dir" ]] || return 1
  for (( i = 0; i <= 2; i++ )); do
    match=("$dir"/(#i)pak${i}.pak(N.[1]))
    if (( $#match )); then
      f="$match[1]"
      PROBED_PRESENT=$((PROBED_PRESENT + 1))
      if [[ ! -r "$f" ]]; then
        PROBED_INVALID=$((PROBED_INVALID + 1))
        [[ -n "$PROBED_UNREADABLE" ]] || PROBED_UNREADABLE="${f:t}"
        [[ -n "$PROBED_FIRST_BAD" ]] || PROBED_FIRST_BAD="pak${i}.pak"
        continue
      fi
      sz=$(file_size "$f")
      PROBED_BYTES=$((PROBED_BYTES + sz))
      mt=$(file_mtime "$f")
      (( mt <= PROBED_MTIME )) || PROBED_MTIME=$mt
      expected=""
      (( require_full && i == 0 )) && expected="$Q2M_PAK0_FULL"
      if pak_complete "$f" "$expected"; then
        PROBED_VALID=$((PROBED_VALID + 1))
      else
        PROBED_INVALID=$((PROBED_INVALID + 1))
        [[ -n "$PROBED_FIRST_BAD" ]] || PROBED_FIRST_BAD="pak${i}.pak"
      fi
    else
      [[ -n "$PROBED_FIRST_BAD" ]] || PROBED_FIRST_BAD="pak${i}.pak"
    fi
  done
  return 0
}

probe_q2_dir() {
  local d=$1 require_full=${2:-1} bdir="" e
  local -a bsub=() done_extras=() pend_extras=()
  local PROBED_VALID=0 PROBED_PRESENT=0 PROBED_INVALID=0 PROBED_BYTES=0 PROBED_MTIME=0 PROBED_FIRST_BAD="" PROBED_UNREADABLE=""
  local EXTRA_STATE EXTRA_DIR EXTRA_BYTES EXTRA_MTIME
  PROBE_IS=absent PROBE_PAKS=0 PROBE_BYTES=0 PROBE_MTIME=0 PROBE_HAS_TEMP=0 PROBE_EXTRAS="" PROBE_EXTRAS_PENDING=""
  [[ -n "$d" && -d "$d" ]] || return 1
  bsub=("$d"/(#i)baseq2(N/[1]))
  if (( $#bsub )); then
    bdir="${bsub[1]:A}"
  else
    bdir=$(find_baseq2 "$d")
  fi
  if [[ -n "$bdir" ]]; then
    probe_base_paks "$bdir" "$require_full" || true
    PROBE_PAKS=$PROBED_VALID
    PROBE_BYTES=$PROBED_BYTES
    PROBE_MTIME=$PROBED_MTIME
  fi
  if baseq2_has_temp_files "$d" "$bdir"; then
    PROBE_HAS_TEMP=1
  fi
  local origin="$d"
  [[ -z "$bdir" ]] || origin=$(origin_dir_from_baseq2 "$bdir")
  for e in "${Q2M_EXTRAS[@]}"; do
    probe_extra_dir "$origin" "$e"
    if [[ "$EXTRA_STATE" == complete ]]; then
      done_extras+=("$e")
      PROBE_BYTES=$((PROBE_BYTES + EXTRA_BYTES))
      (( EXTRA_MTIME <= PROBE_MTIME )) || PROBE_MTIME=$EXTRA_MTIME
    elif [[ "$EXTRA_STATE" == pending ]]; then
      pend_extras+=("$e")
      PROBE_BYTES=$((PROBE_BYTES + EXTRA_BYTES))
    fi
  done
  PROBE_EXTRAS="${(j: :)done_extras}"
  PROBE_EXTRAS_PENDING="${(j: :)pend_extras}"
  if (( ! PROBE_HAS_TEMP && PROBE_PAKS == 3 )); then
    PROBE_IS=found
  elif (( PROBED_PRESENT > 0 || PROBE_HAS_TEMP || $#done_extras > 0 || $#pend_extras > 0 )); then
    PROBE_IS=downloading
  fi
  return 0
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

resolve_q2_steam_depot() {
  if (( Q2M_STEAM_DEPOT_EXPLICIT )); then
    print -r -- "$Q2M_STEAM_DEPOT"
    return 0
  fi
  [[ -n "${HOME:-}" ]] || { print -r -- ""; return 0; }
  local appbundle="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_${Q2M_STEAM_APPID}/depot_${Q2M_STEAM_DEPOTID}"
  local flat="$HOME/Library/Application Support/Steam/steamapps/content/app_${Q2M_STEAM_APPID}/depot_${Q2M_STEAM_DEPOTID}"
  local -a candidates=("$appbundle" "$flat")
  local cand best=""
  local -i best_rank=-1 best_score=-1 rank score
  local PROBE_IS PROBE_PAKS PROBE_BYTES PROBE_MTIME PROBE_HAS_TEMP PROBE_EXTRAS PROBE_EXTRAS_PENDING
  for cand in "${candidates[@]}"; do
    probe_q2_dir "$cand" 1 || continue
    if [[ "$PROBE_IS" == found ]]; then
      rank=2; score=$PROBE_MTIME
    elif [[ "$PROBE_IS" == downloading ]]; then
      rank=1; score=$PROBE_BYTES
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
  local PROBE_IS=absent PROBE_PAKS=0 PROBE_BYTES=0 PROBE_MTIME=0 PROBE_HAS_TEMP=0 PROBE_EXTRAS="" PROBE_EXTRAS_PENDING=""
  DEPOT_DIR=$(resolve_q2_steam_depot)
  probe_q2_dir "$DEPOT_DIR" 1 || true
  DEPOT_IS=$PROBE_IS
  DEPOT_PAKS=$PROBE_PAKS
  DEPOT_BYTES=$PROBE_BYTES
  DEPOT_MTIME=$PROBE_MTIME
  DEPOT_HAS_TEMP=$PROBE_HAS_TEMP
  DEPOT_EXTRAS=$PROBE_EXTRAS
  DEPOT_EXTRAS_PENDING=$PROBE_EXTRAS_PENDING
}

steam_state() {
  local -a candidates=() labels=()
  local cand lbl mf mstate best="" best_is=absent best_lbl=""
  local -i i best_rank=-1 rank best_paks=0
  local PROBE_IS PROBE_PAKS PROBE_BYTES PROBE_MTIME PROBE_HAS_TEMP PROBE_EXTRAS PROBE_EXTRAS_PENDING
  local co bottle
  STEAM_IS=absent STEAM_FOUND_DIR="" STEAM_LABEL="" STEAM_PAKS=0 STEAM_IN_LIVE=0
  if (( Q2M_STEAM_Q2_DIR_EXPLICIT )); then
    if [[ -n "$Q2M_STEAM_Q2_DIR" ]]; then
      candidates+=("$Q2M_STEAM_Q2_DIR")
      labels+=("$(source_label_for_path "$Q2M_STEAM_Q2_DIR" "Steam (Quakes on Mac bottle)")")
    fi
  else
    candidates+=("$STEAM_DIR/steamapps/common/Quake 2")
    labels+=("Steam (Quakes on Mac bottle)")
    if [[ -n "${HOME:-}" ]]; then
      for co in "$HOME/Library/Application Support/CrossOver/Bottles"/*/"drive_c/Program Files (x86)/Steam/steamapps/common/Quake 2"(N/); do
        bottle=${co#*/CrossOver/Bottles/}
        bottle=${bottle%%/*}
        candidates+=("$co")
        labels+=("CrossOver ($bottle)")
      done
    fi
    if [[ "${Q2M_BUNDLE:-checkout}" == checkout && "${QOM_SHARED:-0}" != 1 ]]; then
      candidates+=("$WORK/q2/data/steam" "$WORK/q2/data/imported")
      labels+=("Quake II on Mac" "Quake II on Mac")
    fi
  fi
  for (( i = 1; i <= $#candidates; i++ )); do
    cand=$candidates[i]
    lbl=$labels[i]
    [[ -n "$cand" && -d "$cand" ]] || continue
    mf="${cand:h:h}/appmanifest_${Q2M_STEAM_APPID}.acf"
    mstate=$(manifest_ready_state "$mf")
    probe_q2_dir "$cand" 1 || true
    if [[ "$mstate" == downloading ]]; then
      PROBE_IS=downloading
      PROBE_PAKS=0
    fi
    if [[ "$PROBE_IS" == found ]]; then
      rank=2
    elif [[ "$PROBE_IS" == downloading ]]; then
      rank=1
    else
      rank=0
    fi
    if (( rank > best_rank )); then
      best="$cand"
      best_is=$PROBE_IS
      best_lbl="$lbl"
      best_paks=$PROBE_PAKS
      best_rank=$rank
    fi
  done
  if [[ "$best_is" == found || "$best_is" == downloading ]]; then
    STEAM_IS=$best_is
    STEAM_FOUND_DIR="$best"
    STEAM_LABEL="$best_lbl"
    STEAM_PAKS=$best_paks
    STEAM_IN_LIVE=1
    return 0
  fi
  if has_data "$Q2M_STEAM_COPY"; then
    STEAM_IS=found
    STEAM_FOUND_DIR="$Q2M_STEAM_COPY"
    STEAM_LABEL=$(conf_get steam_source_label)
    [[ -n "$STEAM_LABEL" ]] || STEAM_LABEL="Steam (Quakes on Mac bottle)"
    STEAM_PAKS=$(count_valid_base_paks "$Q2M_STEAM_COPY")
    STEAM_IN_LIVE=0
    return 0
  fi
}

steam_app_state() {
  if [[ "$UNAME_S" == Darwin ]]; then
    if [[ -n "$(ps -axww -o comm= 2>/dev/null | grep -E '(^|/)steam_osx$|/Steam\.app/Contents/MacOS/' || true)" ]]; then
      print -r -- running
      return 0
    fi
    if [[ -d "/Applications/Steam.app" || -d "${HOME:-}/Applications/Steam.app" || -d "${HOME:-}/Library/Application Support/Steam/Steam.AppBundle" ]]; then
      print -r -- stopped
      return 0
    fi
  fi
  print -r -- absent
}

source_dir() {
  case "$1" in
    depot)  print -r -- "$Q2M_DEPOT_COPY" ;;
    steam)  print -r -- "$Q2M_STEAM_COPY" ;;
    folder) print -r -- "$Q2M_IMPORTED" ;;
    free)   print -r -- "$Q2M_DEMO" ;;
  esac
}

busy_now() {
  local what pid
  [[ -f "$Q2M_BUSY" ]] || return 0
  read -r what pid <"$Q2M_BUSY" || true
  [[ -n "${pid:-}" ]] && kill -0 "$pid" 2>/dev/null && print -r -- "$what"
  return 0
}

claim_busy() {
  mkdir -p "$Q2M_STORE"
  (
    local what pid
    : >>"$Q2M_BUSY.guard" || exit 1
    zsystem flock -t 0 "$Q2M_BUSY.guard" || exit 1
    if [[ -f "$Q2M_BUSY" ]] && read -r what pid <"$Q2M_BUSY" && [[ "$pid" == <-> ]] && ! kill -0 "$pid" 2>/dev/null; then
      rm -f "$Q2M_BUSY" || exit 1
    fi
    set -C
    print -r -- "$1 $$" >"$Q2M_BUSY"
  ) || die "Another operation is still running. Wait for it to finish first."
}

point_current() {
  mkdir -p "$Q2M_STORE"
  rm -f "$Q2M_CURRENT.new"
  ln -s "$1" "$Q2M_CURRENT.new"
  if [[ "$UNAME_S" == Darwin ]]; then
    /bin/mv -f -h "$Q2M_CURRENT.new" "$Q2M_CURRENT" 2>/dev/null || true
  else
    mv -f -T "$Q2M_CURRENT.new" "$Q2M_CURRENT" 2>/dev/null || true
  fi
  if [[ -L "$Q2M_CURRENT.new" || "$(readlink "$Q2M_CURRENT" 2>/dev/null)" != "$1" ]]; then
    zmodload -F zsh/files b:zf_ln
    zf_ln -s -f -h "$1" "$Q2M_CURRENT"
    rm -f "$Q2M_CURRENT.new"
  fi
  [[ "$(readlink "$Q2M_CURRENT")" == "$1" ]] || die "the link $Q2M_CURRENT could not be set"
}

copy_in() {
  if [[ "$UNAME_S" == Darwin ]]; then
    cp -c "$1" "$2" 2>/dev/null || cp "$1" "$2"
  else
    cp --reflink=auto "$1" "$2"
  fi
}

folder_verdict() {
  local chosen=${1:A} require_full=${2:-0} copy origin f
  local -a pak0=()
  local PROBED_VALID=0 PROBED_PRESENT=0 PROBED_INVALID=0 PROBED_BYTES=0 PROBED_MTIME=0 PROBED_FIRST_BAD="" PROBED_UNREADABLE=""
  BASE="" VERDICT=ok MESSAGE="pak0.pak found." FOLDER_EXTRAS=""
  BASE=$(find_baseq2 "$chosen")
  if [[ -z "$BASE" ]]; then
    VERDICT=missing
    MESSAGE="No Quake II files (baseq2/pak0.pak) in that folder."
    return 0
  fi
  for copy in "$Q2M_IMPORTED" "$Q2M_STEAM_COPY" "$Q2M_DEPOT_COPY" "$Q2M_DEMO" "$Q2M_CURRENT"; do
    if [[ "${BASE:A}" == "${copy:A}/baseq2" || "${BASE:A}" == "${copy:A}.new/baseq2" ]]; then
      BASE="" VERDICT=missing MESSAGE="That folder is the copy already made."
      return 0
    fi
  done
  origin=$(origin_dir_from_baseq2 "$BASE")
  if baseq2_has_temp_files "$origin" "$BASE"; then
    probe_base_paks "$BASE" "$require_full" || true
    VERDICT=missing
    MESSAGE="${PROBED_FIRST_BAD:-pak0.pak} is incomplete: Steam is still writing it."
    return 0
  fi
  if (( require_full )); then
    probe_base_paks "$BASE" 1 || true
    if [[ -n "$PROBED_UNREADABLE" ]]; then
      VERDICT=missing
      MESSAGE="A file could not be read: $PROBED_UNREADABLE."
      return 0
    fi
    if (( PROBED_VALID < 3 )); then
      VERDICT=missing
      MESSAGE="${PROBED_FIRST_BAD:-pak0.pak} is incomplete: Steam is still writing it."
      return 0
    fi
  else
    pak0=("$BASE"/(#i)pak0.pak(N.[1]))
    if (( ! $#pak0 )); then
      VERDICT=missing
      MESSAGE="No Quake II files (baseq2/pak0.pak) in that folder."
      return 0
    fi
    if [[ ! -r "$pak0[1]" ]]; then
      VERDICT=missing
      MESSAGE="A file could not be read: ${pak0[1]:t}."
      return 0
    fi
    if ! pak_complete "$pak0[1]"; then
      VERDICT=missing
      MESSAGE="pak0.pak is incomplete: Steam is still writing it."
      return 0
    fi
    for f in "$BASE"/(#i)pak[1-9].pak(N.); do
      if [[ ! -r "$f" ]]; then
        VERDICT=missing
        MESSAGE="A file could not be read: ${f:t}."
        return 0
      fi
      if ! pak_complete "$f"; then
        VERDICT=missing
        MESSAGE="${(L)f:t} is incomplete: Steam is still writing it."
        return 0
      fi
    done
    [[ "$(file_size "$pak0[1]")" != "$Q2M_PAK0_DEMO" ]] || MESSAGE="pak0.pak found: the demo's."
  fi
  if [[ "${(L)BASE:t}" == baseq2 ]]; then
    FOLDER_EXTRAS=$(list_complete_extras "$origin")
  fi
  return 0
}

check_folder() {
  [[ -n "${1:-}" ]] || die "usage: q2-metal.zsh check folder <dir>"
  folder_verdict "$1" 0
  print -r -- "folder=${1:A}"
  print -r -- "folder_state=$VERDICT"
  print -r -- "folder_message=$MESSAGE"
  print -r -- "folder_extras=$FOLDER_EXTRAS"
}

copy_game() {
  local chosen=${1:A} to=$2 key=$3 require_full=${4:-0} base parent f e name sub
  local -a list=()
  local -i total=0 free=0
  restore_swap "$to"
  conf_set "$key" ""
  folder_verdict "$chosen" "$require_full"
  if [[ "$VERDICT" != ok ]]; then
    conf_set "$key" "$MESSAGE"
    say "$chosen: $MESSAGE" >&2
    return 1
  fi
  base=$BASE
  parent=$(origin_dir_from_baseq2 "$base")
  COPIED_ORIGIN="$parent"
  for f in "$base"/(#i)pak[0-9].pak(N.) "$base"/(#i)maps.lst(N.); do
    list+=("baseq2/${(L)f:t}" "$f")
  done
  for sub in "$base"/(#i)players(N/); do
    for f in "$sub"/**/*(N.); do
      list+=("baseq2/players/${(L)${f#$sub/}}" "$f")
    done
  done
  if [[ -n "$FOLDER_EXTRAS" ]]; then
    for e in ${=FOLDER_EXTRAS}; do
      for sub in "$parent"/(#i)$e(N/); do
        for f in "$sub"/(#i)pak[0-9].pak(N.); do
          list+=("$e/${(L)f:t}" "$f")
        done
      done
    done
  fi
  for name f in "${list[@]}"; do
    total+=$(file_size "$f")
  done
  conf_set import_total "$total"
  mkdir -p "$Q2M_STORE"
  free=$(df -Pk "$Q2M_STORE" | awk 'NR == 2 { print $4 }')
  if (( free * 1024 < total )) && [[ "$(df -P "$Q2M_STORE" | awk 'NR == 2 { print $1 }')" != "$(df -P "$base" | awk 'NR == 2 { print $1 }')" ]]; then
    conf_set "$key" "Not enough room: $(((total + 500000) / 1000000)) MB are needed."
    say "not enough room in $Q2M_STORE for $(((total + 500000) / 1000000)) MB" >&2
    return 1
  fi
  say "copying $(((total + 500000) / 1000000)) MB of game files from $parent"
  rm -rf "$to.new"
  for name f in "${list[@]}"; do
    mkdir -p "$to.new/${name:h}"
    if ! copy_in "$f" "$to.new/$name"; then
      rm -rf "$to.new"
      conf_set "$key" "A file could not be read: ${f:t}."
      say "$f does not copy" >&2
      return 1
    fi
  done
  local expected=""
  for name f in "${list[@]}"; do
    [[ "$name" == *.pak ]] || continue
    expected=""
    (( require_full )) && [[ "$name" == "baseq2/pak0.pak" ]] && expected="$Q2M_PAK0_FULL"
    if ! pak_complete "$to.new/$name" "$expected"; then
      rm -rf "$to.new"
      conf_set "$key" "The copy did not finish."
      say "copied pak verification failed: $name" >&2
      return 1
    fi
  done
  if ! has_data "$to.new"; then
    rm -rf "$to.new"
    conf_set "$key" "The copy did not finish."
    say "the copy in $to.new has no valid baseq2/pak0.pak" >&2
    return 1
  fi
  rm -rf "$to.old"
  if [[ -e "$to" ]]; then
    if ! mv "$to" "$to.old"; then
      rm -rf "$to.new"
      conf_set "$key" "The copy did not finish."
      say "could not rotate $to" >&2
      return 1
    fi
  fi
  if ! mv "$to.new" "$to"; then
    [[ ! -e "$to.old" ]] || mv "$to.old" "$to" 2>/dev/null || true
    rm -rf "$to.new"
    conf_set "$key" "The copy did not finish."
    say "could not move $to.new into $to" >&2
    return 1
  fi
  rm -rf "$to.old"
  say "the game files are in $to: $(data_kind_label "$to")"
}

import_folder() {
  local dir=$1
  conf_set folder_tried "${dir:A}"
  copy_game "$dir" "$Q2M_IMPORTED" folder_error 0 || return 1
  conf_set folder "${dir:A}"
  conf_set folder_tried ""
}

import_extras() {
  setopt localtraps
  local explicit=${1:-} target="" chosen
  local -a roots=() copied=()
  local root e f
  local EXTRA_STATE EXTRA_DIR EXTRA_BYTES EXTRA_MTIME
  local -A done_map=()
  q2pro_running && die "Q2PROMetal is running: stop it before importing expansions"
  claim_busy import-extras
  trap 'rm -f "$Q2M_BUSY"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  chosen=$(conf_get source)
  if [[ -n "$chosen" ]]; then
    target=$(source_dir "$chosen")
  elif [[ -L "$Q2M_CURRENT" ]]; then
    target="${Q2M_CURRENT:A}"
  fi
  [[ -n "$target" && ( "${target:A}" == "${Q2M_STORE:A}/"* || "${target:A}" == "${Q2M_DEMO:A}" ) ]] || die "import Quake II first before importing expansions"
  target="${target:A}"
  restore_swap "$target"
  has_data "$target" || die "import Quake II first before importing expansions"
  for e in "${Q2M_EXTRAS[@]}"; do restore_swap "$target/$e"; done
  if [[ -n "$explicit" ]]; then
    [[ -d "$explicit" ]] || die "expansions folder does not exist: $explicit"
    roots=("${explicit:A}")
  else
    depot_state
    steam_state
    if [[ "$chosen" == steam ]]; then
      [[ -z "$STEAM_FOUND_DIR" || ! -d "$STEAM_FOUND_DIR" ]] || roots+=("$STEAM_FOUND_DIR")
      [[ -z "$DEPOT_DIR" || ! -d "$DEPOT_DIR" ]] || roots+=("$DEPOT_DIR")
    else
      [[ -z "$DEPOT_DIR" || ! -d "$DEPOT_DIR" ]] || roots+=("$DEPOT_DIR")
      [[ -z "$STEAM_FOUND_DIR" || ! -d "$STEAM_FOUND_DIR" ]] || roots+=("$STEAM_FOUND_DIR")
    fi
  fi
  for root in "${roots[@]}"; do
    for e in "${Q2M_EXTRAS[@]}"; do
      [[ -z "${done_map[$e]:-}" ]] || continue
      probe_extra_dir "$root" "$e"
      [[ "$EXTRA_STATE" == complete ]] || continue
      rm -rf "$target/$e.new" "$target/$e.old"
      mkdir -p "$target/$e.new"
      for f in "$EXTRA_DIR"/(#i)pak[0-9].pak(N.); do
        if ! copy_in "$f" "$target/$e.new/${(L)f:t}" || ! pak_complete "$target/$e.new/${(L)f:t}"; then
          rm -rf "$target/$e.new"
          die "$e/${f:t} could not be copied from $EXTRA_DIR"
        fi
      done
      if [[ -e "$target/$e" ]]; then
        mv "$target/$e" "$target/$e.old" || { rm -rf "$target/$e.new"; die "could not rotate $target/$e"; }
      fi
      if ! mv "$target/$e.new" "$target/$e"; then
        [[ ! -e "$target/$e.old" ]] || mv "$target/$e.old" "$target/$e" 2>/dev/null || true
        rm -rf "$target/$e.new"
        die "could not install $target/$e"
      fi
      rm -rf "$target/$e.old"
      done_map[$e]=1
      copied+=("$e")
    done
  done
  (( $#copied > 0 )) || die "no complete expansions (rogue, xatrix, ctf) found to import"
  say "imported expansions (${(j: :)copied}) into $target"
}

use_source() {
  setopt localtraps
  local what=${1:-} step="" dir=""
  local origin_path="" origin_label=""
  COPIED_ORIGIN=""
  claim_busy "use-$what"
  trap 'rm -f "$Q2M_BUSY"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  shift 2>/dev/null || true
  case "$what" in
    depot)
      (( $# == 0 )) || die "usage: q2-metal.zsh use depot | use steam | use free | use folder <dir> | use none"
      depot_state
      if [[ "$DEPOT_IS" == found ]]; then
        if ! { has_data "$Q2M_DEPOT_COPY" && q2pro_running; }; then
          step=use-depot
        fi
      elif has_data "$Q2M_DEPOT_COPY"; then
        step=""
      else
        die "Steam depot $Q2M_STEAM_DEPOTID is not ready (depot=$DEPOT_IS): run $Q2M_DEPOT_COMMAND in macOS Steam's console"
      fi ;;
    steam)
      (( $# == 0 )) || die "usage: q2-metal.zsh use steam"
      steam_state
      [[ "$STEAM_IS" == found ]] || die "no complete existing Quake II install found (steam=$STEAM_IS): use depot, use folder <dir>, or use free"
      if (( STEAM_IN_LIVE )) && ! { has_data "$Q2M_STEAM_COPY" && q2pro_running; }; then
        step=use-steam
      fi ;;
    free)
      (( $# == 0 )) || die "usage: q2-metal.zsh use free"
      step=use-free ;;
    folder)
      dir=${1:-}
      [[ -n "$dir" ]] || die "usage: q2-metal.zsh use folder <dir>"
      shift
      (( $# == 0 )) || die "usage: q2-metal.zsh use folder <dir>"
      [[ "$(conf_get source)" != folder ]] || ! q2pro_running || die "Q2PROMetal is running on the copy that would be replaced: stop it first"
      step=use-folder ;;
    none)
      conf_set source ""; conf_set source_path ""; conf_set source_label ""
      conf_set folder_error ""; conf_set folder_tried ""; conf_set depot_error ""; conf_set steam_error ""; conf_set free_error ""
      rm -f "$Q2M_CURRENT"
      say "no source is chosen (the copied data stays on disk)"
      return 0 ;;
    *)
      die "usage: q2-metal.zsh use depot | use steam | use free | use folder <dir> | use none" ;;
  esac

  if [[ -n "$step" ]]; then
    case "$what" in
      depot)  copy_game "$DEPOT_DIR" "$Q2M_DEPOT_COPY" depot_error 1 ;;
      steam)  copy_game "$STEAM_FOUND_DIR" "$Q2M_STEAM_COPY" steam_error 1 ;;
      free)   fetch_demo ;;
      folder) import_folder "$dir" ;;
    esac || return 1
  fi

  case "$what" in
    depot)
      if [[ -n "$step" ]]; then
        origin_path="${DEPOT_DIR:A}"
        conf_set depot_source_path "$origin_path"
      else
        origin_path=$(conf_get depot_source_path)
        [[ -n "$origin_path" ]] || origin_path="${DEPOT_DIR:+${DEPOT_DIR:A}}"
        [[ -n "$origin_path" ]] || origin_path="$Q2M_DEPOT_COPY"
      fi
      origin_label="Steam (macOS)" ;;
    steam)
      if (( STEAM_IN_LIVE )); then
        origin_path="${STEAM_FOUND_DIR:A}"
        origin_label="${STEAM_LABEL:-$(source_label_for_path "$origin_path" "Steam (Quakes on Mac bottle)")}"
        conf_set steam_source_path "$origin_path"
        conf_set steam_source_label "$origin_label"
      else
        origin_path=$(conf_get steam_source_path)
        origin_label=$(conf_get steam_source_label)
        [[ -n "$origin_path" ]] || origin_path="$Q2M_STEAM_COPY"
        [[ -n "$origin_label" ]] || origin_label="Steam (Quakes on Mac bottle)"
      fi ;;
    free)
      origin_path="$Q2M_DEMO"
      origin_label="Free 1998 Demo" ;;
    folder)
      origin_path="${COPIED_ORIGIN:-${dir:A}}"
      origin_label=$(source_label_for_path "$origin_path" "Existing Quake II folder") ;;
  esac

  [[ "$what" == folder ]] || { conf_set folder_error ""; conf_set folder_tried ""; }
  [[ "$what" != depot ]] || conf_set depot_error ""
  [[ "$what" != steam ]] || conf_set steam_error ""
  [[ "$what" != free ]] || conf_set free_error ""
  conf_set source "$what"
  conf_set source_path "$origin_path"
  conf_set source_label "$origin_label"
  point_current "$(source_dir "$what")"
  prepare_home
  say "Quake II Native uses $what: $(data_kind_label "$(source_dir "$what")")"
}

cmd_import() {
  local sub=${1:-} chosen
  case "$sub" in
    "")
      chosen=$(conf_get source)
      if [[ "$chosen" == (depot|steam|free) ]]; then
        use_source "$chosen"
      elif [[ "$chosen" == folder ]]; then
        local f=$(conf_get folder)
        [[ -n "$f" ]] || die "no folder recorded for source=folder: pass q2-metal.zsh import folder <dir>"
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
            die "no ready Quake II source found: run scripts/q2-metal.zsh source or pass import folder <dir>"
          fi
        fi
      fi ;;
    depot|steam|free)
      shift
      (( $# == 0 )) || die "usage: q2-metal.zsh import [depot | steam | free | folder <dir> | extras [dir] | <dir>]"
      use_source "$sub" ;;
    folder)
      shift
      use_source folder "$@" ;;
    extras)
      shift
      (( $# <= 1 )) || die "usage: q2-metal.zsh import extras [dir]"
      import_extras "${1:-}" ;;
    *)
      (( $# == 1 )) || die "usage: q2-metal.zsh import [depot | steam | free | folder <dir> | extras [dir] | <dir>]"
      use_source folder "$sub" ;;
  esac
}

depot_path_is_canonical() {
  local d=${1:-} real store_real
  [[ -n "$d" && -d "$d" && ! -L "$d" ]] || return 1
  [[ ! -L "${d:h}" && ! -L "${d:h:h}" && ! -L "${d:h:h:h}" ]] || return 1
  real="${d:A}"
  store_real="${Q2M_STORE:A}"
  [[ "$real" == */steamapps/content/app_${Q2M_STEAM_APPID}/depot_${Q2M_STEAM_DEPOTID} ]] || return 1
  [[ "$real" != "$store_real" && "$real" != "$store_real"/* ]] || return 1
  [[ "$store_real" != "$real" && "$store_real" != "$real"/* ]] || return 1
  return 0
}

depot_can_remove() {
  local d=${1:-$DEPOT_DIR}
  [[ "$(conf_get source)" == depot ]] || return 1
  has_data "$Q2M_DEPOT_COPY" || return 1
  depot_path_is_canonical "$d"
}

cmd_remove_depot_download() {
  local busy=$(busy_now)
  [[ -z "$busy" ]] || die "$busy is still running: wait for it, then try again"
  [[ "$(conf_get source)" == depot ]] || die "cannot remove Steam depot download: active source is not depot"
  has_data "$Q2M_DEPOT_COPY" || die "cannot remove Steam depot download: Quake II Native has no depot copy yet"
  depot_state
  depot_path_is_canonical "$DEPOT_DIR" || die "refusing to remove non-depot or symlinked path: ${DEPOT_DIR:-<empty>}"
  local -i bytes=$(tree_bytes "$DEPOT_DIR")
  if [[ "$UNAME_S" != Darwin ]]; then
    say "remove-depot-download is a no-op on $UNAME_S (would move $DEPOT_DIR, $bytes bytes, to ~/.Trash on macOS)"
    return 0
  fi
  local trash="${HOME:?HOME is not set}/.Trash"
  mkdir -p "$trash"
  local ts=$(date '+%Y-%m-%d %H-%M-%S')
  local target="$trash/depot_${Q2M_STEAM_DEPOTID} $ts"
  [[ ! -e "$target" ]] || target="$target.$$"
  mv -- "$DEPOT_DIR" "$target" || die "could not move $DEPOT_DIR to $target"
  say "moved Steam depot download to $target ($bytes bytes freed)"
}

pref_default() {
  case "$1" in
    fps)           print -r -- 240 ;;
    metal_hud)     print -r -- 0 ;;
    skip_launcher) print -r -- 0 ;;
    debug_logging) print -r -- 0 ;;
    config_preset) print -r -- "" ;;
    *)             return 1 ;;
  esac
}

pref_valid() {
  case "$1" in
    config_preset)                         [[ "$2" == (default|starter) ]] ;;
    fps)                                   [[ "$2" == (240|125|0) ]] ;;
    metal_hud|skip_launcher|debug_logging) [[ "$2" == (0|1) ]] ;;
    *)                                     return 1 ;;
  esac
}

pref_get() {
  local key=$1 val
  pref_default "$key" >/dev/null || die "unknown preference key: $key (expected fps, metal_hud, skip_launcher, debug_logging, or config_preset)"
  val=$(kv_get "$Q2M_PREFS_CONF" "$key")
  if [[ -n "$val" ]] && pref_valid "$key" "$val"; then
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
        print -r -- "config_preset=$(pref_get config_preset)"
      elif (( $# == 1 )); then
        pref_get "$1"
      else
        die "usage: q2-metal.zsh prefs [get [key] | set key=val ...]"
      fi ;;
    set)
      (( $# >= 1 )) || die "usage: q2-metal.zsh prefs set key=val ..."
      if (( $# == 2 )) && [[ "$1" != *=* ]]; then
        keys=("$1"); vals=("$2")
      else
        for arg in "$@"; do
          [[ "$arg" == *=* ]] || die "usage: q2-metal.zsh prefs set key=val ..."
          keys+=("${arg%%=*}")
          vals+=("${arg#*=}")
        done
      fi
      for (( i = 1; i <= $#keys; i++ )); do
        k=$keys[i]; v=$vals[i]
        [[ "$k" != config_preset ]] || die "use apply-defaults to change config_preset"
        pref_default "$k" >/dev/null || die "unknown preference key: $k (expected fps, metal_hud, skip_launcher, or debug_logging)"
        pref_valid "$k" "$v" || die "invalid value '$v' for preference $k"
      done
      for (( i = 1; i <= $#keys; i++ )); do
        kv_set "$Q2M_PREFS_CONF" "$keys[i]" "$vals[i]"
      done ;;
    *)
      die "usage: q2-metal.zsh prefs [get [key] | set key=val ...]" ;;
  esac
}

cmd_set_pref() {
  local key=$1 val=${2:-}
  [[ -n "$val" ]] || die "missing value for $key"
  pref_valid "$key" "$val" || die "invalid value '$val' for $key"
  kv_set "$Q2M_PREFS_CONF" "$key" "$val"
}

discover_config_in_root() {
  local root=$1 label=$2 skip=$3 cand resolved mtime
  local -a cfg=()
  [[ -n "$root" && -d "$root" ]] || return 0
  for cand in "$root"/(#i)baseq2(N/); do
    resolved=${cand:A}
    [[ "$resolved" != "$skip" ]] || continue
    [[ -z "${_CFG_SEEN[$resolved]:-}" ]] || continue
    _CFG_SEEN[$resolved]=1
    cfg=("$resolved"/(#i)config.cfg(N.[1]) "$resolved"/(#i)autoexec.cfg(N.[1]))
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
  local skip="${Q2M_HOME:A}/baseq2"
  local -A _CFG_SEEN=()
  local -i _CFG_BEST_MTIME=-1
  local src_path=$(conf_get source_path) src_label=$(conf_get source_label) d f
  local -a cfgs=()

  if [[ -n "$src_path" && -d "$src_path" ]]; then
    discover_config_in_root "$src_path" "${src_label:-Existing Quake II folder}" "$skip"
  fi
  d=$(data_dir)
  if [[ -n "$d" && -d "$d" ]] && [[ -z "$src_path" || "${d:A}" != "${src_path:A}" ]]; then
    discover_config_in_root "$d" "${src_label:-Existing Quake II folder}" "$skip"
  fi
  if [[ -n "${STEAM_FOUND_DIR:-}" && -d "$STEAM_FOUND_DIR" ]]; then
    discover_config_in_root "$STEAM_FOUND_DIR" "${STEAM_LABEL:-Steam (Quakes on Mac bottle)}" "$skip"
  fi
  if [[ -n "$DETECTED_CONFIG_DIR" ]]; then
    for f in "$DETECTED_CONFIG_DIR"/*.(#i)cfg(N.); do
      [[ "${(L)f:t}" != quakeonmac.cfg ]] || continue
      cfgs+=("$f")
    done
    DETECTED_CONFIG_COUNT=$#cfgs
  fi
}

resolve_config_dir() {
  local raw=${1:-} resolved cand f
  local -a cfgs=()
  [[ -n "$raw" && -d "$raw" ]] || die "config directory does not exist: ${raw:-<empty>}"
  resolved=${raw:A}
  for f in "$resolved"/*.(#i)cfg(N.); do
    [[ "${(L)f:t}" != quakeonmac.cfg ]] || continue
    cfgs+=("$f")
  done
  if (( $#cfgs > 0 )); then
    print -r -- "$resolved"
    return 0
  fi
  for cand in "$resolved"/(#i)baseq2(N/); do
    cfgs=()
    for f in "$cand"/*.(#i)cfg(N.); do
      [[ "${(L)f:t}" != quakeonmac.cfg ]] || continue
      cfgs+=("$f")
    done
    if (( $#cfgs > 0 )); then
      print -r -- "${cand:A}"
      return 0
    fi
  done
  die "no importable .cfg files found in $resolved"
}

import_config() {
  local src_dir="" dst="$Q2M_HOME/baseq2" bdir="$Q2M_WORK/backups" ts f base bpath
  local -a cfgs=()
  local busy=$(busy_now)
  q2pro_running && die "Q2PROMetal is running and would overwrite config.cfg on exit: stop it first"
  [[ -z "$busy" ]] || die "$busy is still running: wait for it, then try again"
  if [[ -n "${1:-}" ]]; then
    src_dir=$(resolve_config_dir "$1")
  else
    steam_state
    discover_config
    [[ -n "$DETECTED_CONFIG_DIR" ]] || die "no Quake II config found to import (pass a directory to import-config <dir>)"
    src_dir="$DETECTED_CONFIG_DIR"
  fi
  [[ "${src_dir:A}" != "${dst:A}" ]] || die "config source is already $dst"
  for f in "$src_dir"/*.(#i)cfg(N.); do
    [[ "${(L)f:t}" != quakeonmac.cfg ]] || continue
    cfgs+=("$f")
  done
  (( $#cfgs > 0 )) || die "no importable .cfg files found in $src_dir"
  mkdir -p "$dst"
  ts=$(date '+%Y%m%d-%H%M%S')
  for f in "${cfgs[@]}"; do
    base="${f:t}"
    [[ "${(L)base}" == (config.cfg|autoexec.cfg) ]] && base="${(L)base}"
    if [[ -f "$dst/$base" ]]; then
      mkdir -p "$bdir"
      bpath="$bdir/$base.$ts"
      [[ ! -e "$bpath" ]] || bpath="$bpath.$$"
      cp -f "$dst/$base" "$bpath" || die "could not back up existing $base"
    fi
    cp -f "$f" "$dst/$base" || die "could not copy ${f:t} from $src_dir"
    [[ "$base" != config.cfg ]] || kv_set "$Q2M_PREFS_CONF" config_preset ""
  done
  kv_set "$Q2M_CONFIG_CONF" config_source "$src_dir"
  say "imported $#cfgs config file(s) from $src_dir"
}

cmd_apply_defaults() {
  q2pro_running && die "Q2PROMetal is running. Close the game before changing its config."
  local busy=$(busy_now)
  [[ -z "$busy" ]] || die "Another operation is still running. Wait for it to finish first."
  local Q2M_FOV=$Q2M_FOV
  [[ $1 != default ]] || Q2M_FOV=90
  write_defaults apply "$1"
  local zoom_cfg="$Q2M_HOME/baseq2/quakeonmac.cfg"
  if [[ ! -e "$zoom_cfg" || "$(head -n 1 "$zoom_cfg")" == '// written by scripts/q2-metal.zsh '* ]]; then
    write_cfg "$Q2M_HOME"
  fi
  kv_set "$Q2M_PREFS_CONF" config_preset "$1"
  say "applied $1 to $Q2M_HOME/baseq2/config.cfg"
}

write_defaults() {
  local preset=${2:-starter}
  local dst="$Q2M_HOME/baseq2" cfg="$Q2M_HOME/baseq2/config.cfg" bdir="$Q2M_WORK/backups"
  local tmp_defaults="$dst/.ql-feel.$$" tmp_out="$cfg.tmp.$$" ts bpath key
  mkdir -p "$dst"
  {
    cat <<SETTINGS
cvar fov $Q2M_FOV
cvar hand 0
cvar cl_gun 1
cvar crosshair 1
cvar scr_weaponbar 0 1
cvar ch_scale 1
cvar ch_health 0
cvar ch_red 1
cvar ch_green 1
cvar ch_blue 1
cvar ch_alpha 1
cvar viewsize 100
cvar sensitivity $Q2M_SENS
cvar m_yaw $Q2M_YAW
cvar m_pitch $Q2M_YAW
cvar m_raw 1
cvar m_filter 0
cvar m_accel 0
cvar m_autosens 0
cvar freelook 1
cvar cl_run 1
cvar run_pitch 0.002 0
cvar run_roll 0.005 0
cvar bob_pitch 0.002 0
cvar bob_roll 0.002 0
cvar bob_up 0.005 0
cvar vid_gamma 1.0 0.80
cvar intensity 2
cvar gl_modulate 1
cvar gl_brightness 0 0.15
cvar gl_coloredlightmaps 1
cvar gl_dynamic 1
cvar gl_polyblend 1
cvar cl_blend 1
cvar cl_lights 1
cvar cl_particles 1
cvar cl_railtrail_type 0 2
cvar cl_railcore_width 2
cvar gl_partscale 2
cvar gl_shadows 0
cvar gl_brightskin 0 1
cvar gl_picmip 0
cvar gl_texturemode GL_LINEAR_MIPMAP_LINEAR
cvar gl_anisotropy 16
cvar gl_multisamples 4
cvar gl_swapinterval 0
cvar gl_finish 0
cvar scr_scale 0
cvar con_scale 0
cvar ui_scale 0
cvar gl_bilerp_pics 1
cvar gl_bilerp_chars 1
cvar gl_fontshadow 1
cvar cl_async 1
cvar cl_maxfps 125
cvar cl_maxpackets 62 125
cvar ui_colorservers 0 1
cvar ui_hide_bots 0 1
cvar cl_packetdup 1
cvar cl_instantpacket 1
cvar cl_protocol 0
cvar cl_updaterate 0
cvar cl_predict 1
cvar rate 25000
cvar cl_vwep 1
cvar g_select_empty 0
cvar allow_download 1
cvar allow_download_maps 1
cvar allow_download_models 1
cvar allow_download_pics 1
cvar allow_download_players 1
cvar allow_download_sounds 1
cvar allow_download_textures 1
cvar cl_http_downloads 1
cvar s_enable 1 2
cvar al_hrtf 2
cvar s_ambient 1 2
cvar s_mixahead 0.1 0.08
cvar s_khz 44
SETTINGS
    cat <<'BINDS'
bind w +forward
bind s +back
bind a +moveleft
bind d +moveright
bind CTRL +movedown
bind SPACE +moveup
bind SHIFT +speed
bind MOUSE1 +attack
bind F12 screenshot
bind TAB score
bind 1 use Blaster
bind 2 use Shotgun
bind 3 use Super Shotgun
bind 4 use Machinegun
bind 5 use Chaingun
bind 6 use Grenade Launcher
bind 7 use Rocket Launcher
bind 8 use HyperBlaster
bind 9 use Railgun
bind 0 use BFG10K
BINDS
    if [[ $preset != default ]]; then
      cat <<'BINDS'
bind c use Super Shotgun
bind q use Rocket Launcher
bind e use Chaingun
bind r use Railgun
bind t use Grenade Launcher
bind f use HyperBlaster
bind g use grenades
BINDS
    fi
    for key in ${=Q2M_ZOOM_KEY}; do
      print -r -- "bind $key +qzoom"
    done
  } >"$tmp_defaults"
  local input=/dev/null
  if [[ "$1" == apply && -f "$cfg" ]]; then
    input="$cfg"
    mkdir -p "$bdir"
    ts=$(date '+%Y%m%d-%H%M%S')
    bpath="$bdir/config.cfg.$ts"
    [[ ! -e "$bpath" ]] || bpath="$bpath.$$"
    cp -f "$cfg" "$bpath" || { rm -f "$tmp_defaults"; die "Could not back up the existing config."; }
  fi
  awk -v preset="$preset" '
      NR == FNR {
        if ($1 == "cvar") {
          k = tolower($2)
          cord[++nc] = k
          ccanon[k] = $2
          cval[k] = (preset == "starter" && NF == 4) ? $4 : $3
        } else if ($1 == "bind") {
          k = tolower($2)
          if (!(k in bval)) bord[++nb] = k
          bcanon[k] = $2
          sub(/^bind [^ ]+ /, "")
          bval[k] = $0
        }
        next
      }
      {
        line = $0
        sub(/\r$/, "", line)
        nf = split(line, tok)
        if (nf >= 3 && (tolower(tok[1]) == "seta" || tolower(tok[1]) == "set") && tok[2] ~ /^[A-Za-z0-9_]+$/) {
          cname = tolower(tok[2])
          if (cname in cval) {
            if (!(cname in cseen)) {
              print "seta " ccanon[cname] " \"" cval[cname] "\""
              cseen[cname] = 1
            }
            next
          }
        }
        if (nf >= 3 && tolower(tok[1]) == "bind") {
          bk = tok[2]
          gsub(/^"|"$/, "", bk)
          lbk = tolower(bk)
          if (lbk in bval) {
            if (!(lbk in bseen)) {
              print "bind " bcanon[lbk] " \"" bval[lbk] "\""
              bseen[lbk] = 1
            }
            next
          }
        }
        print line
      }
      END {
        for (i = 1; i <= nc; i++) {
          k = cord[i]
          if (!(k in cseen)) {
            print "seta " ccanon[k] " \"" cval[k] "\""
          }
        }
        for (i = 1; i <= nb; i++) {
          k = bord[i]
          if (!(k in bseen)) {
            print "bind " bcanon[k] " \"" bval[k] "\""
          }
        }
      }
  ' "$tmp_defaults" "$input" >"$tmp_out" || { rm -f "$tmp_defaults" "$tmp_out"; die "Could not apply the preset."; }
  rm -f "$tmp_defaults"
  if [[ "$1" == seed ]]; then
    if ln "$tmp_out" "$cfg" 2>/dev/null; then
      kv_set "$Q2M_PREFS_CONF" config_preset "$preset"
    elif [[ ! -e "$cfg" && ! -L "$cfg" ]]; then
      rm -f "$tmp_out"
      die "Could not seed Starter settings."
    fi
    rm -f "$tmp_out"
  else
    mv -f "$tmp_out" "$cfg" || { rm -f "$tmp_out"; die "Could not save the updated config."; }
  fi
}

bundle_ready() {
  [[ -x "$Q2M_BIN/launch" && -x "$Q2M_BIN/q2pro" && -f "$Q2M_APP/Contents/Info.plist" && -f "$Q2M_APP_RES/launcher.conf" ]] || return 1
  [[ "$UNAME_S" != Darwin || -f "$Q2M_APP_RES/q2pro.metallib" ]]
}

data_status() {
  local chosen=$(conf_get source) folder=$(conf_get folder) busy=$(busy_now) d=""
  local ready=0 base_ready=0 base_paks=0 kind="" extras=""
  local tried=$(conf_get folder_tried) imported_from=""
  local folder_state=none folder_message="" folder_extras="" copying=""
  local free_state=absent free_message="" part=""
  local -a parts=("$Q2M_DOWNLOADS"/q2-314-demo-x86.exe.lock.stage.*/q2-314-demo-x86.exe.part(Nom[1]))
  part="${parts[1]:-}"
  local in_use_path="" in_use_label="" home_cfg_present=no
  local import_total=0
  depot_state
  steam_state
  discover_config
  d=$(data_dir)
  if [[ -n "$d" ]]; then
    kind=$(kind_of "$d")
    base_paks=$(count_valid_base_paks "$d")
    has_data "$d" && base_ready=1
    extras=$(list_complete_extras "$d")
  fi
  has_data "$Q2M_CURRENT" && ready=1

  if (( ready )); then
    in_use_path=$(conf_get source_path)
    in_use_label=$(conf_get source_label)
    [[ -n "$in_use_path" ]] || in_use_path="$d"
    if [[ -z "$in_use_label" ]]; then
      case "$chosen" in
        depot)  in_use_label="Steam (macOS)" ;;
        steam)  in_use_label="${STEAM_LABEL:-Steam (Quakes on Mac bottle)}" ;;
        free)   in_use_label="Free 1998 Demo" ;;
        folder) in_use_label="Existing Quake II folder" ;;
      esac
    fi
  fi
  if [[ -f "$Q2M_HOME/baseq2/config.cfg" || -f "$Q2M_HOME/baseq2/autoexec.cfg" ]]; then
    home_cfg_present=yes
  fi

  has_data "$Q2M_IMPORTED" && imported_from=$folder
  [[ "$busy" != use-folder ]] || copying="$Q2M_IMPORTED.new"
  [[ "$busy" != use-steam ]] || copying="$Q2M_STEAM_COPY.new"
  [[ "$busy" != use-depot ]] || copying="$Q2M_DEPOT_COPY.new"
  if [[ -n "$copying" ]]; then
    import_total=$(conf_get import_total)
    [[ "$import_total" == <-> ]] || import_total=0
  fi

  if [[ "$busy" == use-folder ]]; then
    folder_state=importing
    folder=${tried:-$folder}
  elif [[ -n "$(conf_get folder_error)" ]]; then
    folder_state=missing
    folder_message=$(conf_get folder_error)
    folder=$tried
  elif has_data "$Q2M_IMPORTED"; then
    folder_state=ok
    folder_message="pak0.pak found."
    [[ "$(kind_of "$Q2M_IMPORTED")" != free ]] || folder_message="pak0.pak found: the demo's."
    folder_extras=$(list_complete_extras "$Q2M_IMPORTED")
  else
    folder=""
  fi

  if [[ "$busy" == use-free ]]; then
    free_state=downloading
  elif has_data "$Q2M_DEMO"; then
    free_state=ready
  elif [[ -n "$(conf_get free_error)" ]]; then
    free_state=failed
    free_message=$(conf_get free_error)
  fi

  print -r -- "ready=$ready"
  print -r -- "source=$chosen"
  print -r -- "data=$d"
  print -r -- "data_kind=$kind"
  print -r -- "baseq2_ready=$base_ready"
  print -r -- "baseq2_paks=$base_paks"
  print -r -- "extras=$extras"
  print -r -- "in_use_path=$in_use_path"
  print -r -- "in_use_label=$in_use_label"
  print -r -- "depot=$DEPOT_IS"
  print -r -- "depot_dir=$DEPOT_DIR"
  print -r -- "depot_paks=$DEPOT_PAKS"
  print -r -- "depot_bytes=$DEPOT_BYTES"
  print -r -- "depot_total=$Q2M_DEPOT_DOWNLOAD"
  print -r -- "depot_copied=$( has_data "$Q2M_DEPOT_COPY" && print 1 || print 0 )"
  print -r -- "depot_message=$(conf_get depot_error)"
  print -r -- "depot_extras=$DEPOT_EXTRAS"
  print -r -- "depot_extras_pending=$DEPOT_EXTRAS_PENDING"
  print -r -- "depot_removable=$( depot_can_remove "$DEPOT_DIR" && print 1 || print 0 )"
  print -r -- "steam=$STEAM_IS"
  print -r -- "steam_dir=$STEAM_FOUND_DIR"
  print -r -- "steam_label=$STEAM_LABEL"
  print -r -- "steam_paks=$STEAM_PAKS"
  print -r -- "steam_copied=$( has_data "$Q2M_STEAM_COPY" && print 1 || print 0 )"
  print -r -- "steam_message=$(conf_get steam_error)"
  print -r -- "steam_app=$(steam_app_state)"
  print -r -- "folder=$folder"
  print -r -- "folder_state=$folder_state"
  print -r -- "folder_message=$folder_message"
  print -r -- "folder_extras=$folder_extras"
  print -r -- "imported_from=$imported_from"
  print -r -- "free=$free_state"
  print -r -- "free_bytes=$( [[ "$free_state" == downloading ]] && file_size "$part" || print 0 )"
  print -r -- "free_total=$Q2DEMO_SIZE"
  print -r -- "free_message=$free_message"
  print -r -- "import_bytes=$( [[ -n "$copying" ]] && tree_bytes "$copying" || print 0 )"
  print -r -- "import_total=$import_total"
  print -r -- "home_dir=$Q2M_HOME"
  print -r -- "home_config_present=$home_cfg_present"
  print -r -- "home_config_dir=$Q2M_HOME/baseq2"
  print -r -- "detected_config_dir=$DETECTED_CONFIG_DIR"
  print -r -- "detected_config_label=$DETECTED_CONFIG_LABEL"
  print -r -- "detected_config_count=$DETECTED_CONFIG_COUNT"
  print -r -- "imported_config_from=$(kv_get "$Q2M_CONFIG_CONF" config_source)"
  print -r -- "pref_fps=$(pref_get fps)"
  print -r -- "pref_metal_hud=$(pref_get metal_hud)"
  print -r -- "pref_skip_launcher=$(pref_get skip_launcher)"
  print -r -- "pref_debug_logging=$(pref_get debug_logging)"
  print -r -- "pref_config_preset=$(pref_get config_preset)"
  print -r -- "bundle_dir=$Q2M_APP"
  print -r -- "bundle_ready=$( bundle_ready && print 1 || print 0 )"
  print -r -- "busy=$busy"
}

collect_report_ours() {
  local f=$1 p a app_base="${Q2M_APP:t}"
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
    "$Q2M_APP"/*) return 0 ;;
    *.app/*)
      a=${p%%.app/*}; a=${a##*/}.app
      case "$a" in
        "Quake II Native.app"|"Q2PROMetal.app"|"$app_base") return 0 ;;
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
    \( -name 'q2pro*' -o -name 'FirstStart*' -o -name 'launch*' -o -name 'Q2PROMetal*' -o -name 'Quake II Native*' \) \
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

collect_graphics_settings() {
  local f="$Q2M_HOME/baseq2/config.cfg"
  if [[ ! -f "$f" ]]; then
    print -r -- "none (no config.cfg in Q2M_HOME/baseq2)"
    return 0
  fi
  print -r -- "[config.cfg]"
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
      allow = (lk ~ /^vid_[a-z0-9_]+$/ || lk ~ /^gl_[a-z0-9_]+$/ || lk == "r_maxfps")
      if (!allow || lk ~ /password|token|guid|key/) { skipped++; next }
      if (v ~ /^([+-]?[0-9]+(\.[0-9]+)?|[A-Za-z][A-Za-z0-9_.-]{0,31})$/) {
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

collect_player_names() {
  local f
  for f in "$Q2M_HOME/baseq2/config.cfg" "$Q2M_HOME/baseq2/autoexec.cfg"; do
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
      }' "$f"
  done | LC_ALL=C awk '
    { l = tolower($0) }
    length($0) >= 2 && l !~ /^(admin|user|users|mac|test|game|guest|root|home|apple|steam|shared|quake|quake2|q2pro|metal|native|player|unnamed|layer|async|error|frame|stats|window|console)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq
}

collect_redact() {
  local hosts_long=$1 hosts_short=$2 users_file=$3 full_name=$4 players_long=$5 players_short=$6 drop_chat=${7:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q2M_R_HOME="$hpath" Q2M_R_FULLNAME="$full_name" \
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
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team)[ \t]+/) return 1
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
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?([a-z0-9_]*password[a-z0-9_]*|token)[ \t]+/)) {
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
      while (match(ls, /\\([a-z0-9_]*password[a-z0-9_]*|token)\\/)) {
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
      secret_key = "([a-z0-9_]*password[a-z0-9_]*|passwd|pwd|token|ticket|session|secret|" \
        "crashreporterkey|deviceidentifierforvendor|bootsessionuuid|sleepwakeuuid)[\"\047]?[ \t]*[:=][ \t]*[\"\047]?"
      secret_value = "^[^\"\047&,; \t}]+"
      u_pfx = "/Users/"; h_pfx = "/home/"
      u_rep = u_pfx "USER"; h_rep = h_pfx "USER"
      ue_pfx = "\\\\/Users\\\\/"; he_pfx = "\\\\/home\\\\/"
      ue_rep = "\\/Users\\/USER"; he_rep = "\\/home\\/USER"
      home = ENVIRON["Q2M_R_HOME"]
      fullname = ENVIRON["Q2M_R_FULLNAME"]
      split("admin user users mac test game guest root home apple steam shared quake quake2 q2pro metal native", w, " ")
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
  local file=$1 hosts_long=$2 hosts_short=$3 users_file=$4 full_name=$5 players_long=$6 players_short=$7 check_chat=${8:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  Q2M_R_HOME="$hpath" Q2M_R_FULLNAME="$full_name" \
  LC_ALL=C awk -v hlong="$hosts_long" -v hshort="$hosts_short" -v ufile="$users_file" \
      -v plong="$players_long" -v pshort="$players_short" -v chkchat="$check_chat" '
    function is_chat(s,    ls) {
      if (s ~ /\031[ \t]*:[ \t]/) return 1
      ls = tolower(s)
      if (ls ~ /^[ \t]*\]?[ \t]*(say|say_team)[ \t]+/) return 1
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
      while (match(ls, /([a-z0-9_]*password[a-z0-9_]*|token)["\047]?[ \t]*[:=][ \t]*["\047]?/)) {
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
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?([a-z0-9_]*password[a-z0-9_]*|token)[ \t]+/)) {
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
      while (match(ls, /\\([a-z0-9_]*password[a-z0-9_]*|token)\\/)) {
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
      home = ENVIRON["Q2M_R_HOME"]
      fullname = ENVIRON["Q2M_R_FULLNAME"]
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
        if (index(s, home) > 0) { leaked = 1; exit 1 }
        hesc = home; gsub(/\//, "\\/", hesc)
        if (hesc != home && index(s, hesc) > 0) { leaked = 1; exit 1 }
      }
      for (i = 1; i <= nu; i++) {
        if (users[i] != "USER" && (index(s, u_pfx users[i]) || index(s, h_pfx users[i]) || index(s, ue_pfx users[i]) || index(s, he_pfx users[i]))) { leaked = 1; exit 1 }
      }
      ls = tolower(s)
      for (i = 1; i <= nl; i++) if (index(ls, tolower(lit[i])) > 0) { leaked = 1; exit 1 }
      for (i = 1; i <= ns; i++) if (has_word(s, sh[i])) { leaked = 1; exit 1 }
      clean = s
      gsub(/HOST|NAME|PLAYER|USER|STEAMID|REDACTED|EMAIL|MAC-ADDRESS|IP/, "", clean)
      lclean = tolower(clean)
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
        print -r -- "[Quake II Native: trimmed to header + last $((max_bytes / 1000000)) MB of ${src:t}]"
      else
        print -r -- "[Quake II Native: only the last $((max_bytes / 1000000)) MB of ${src:t}]"
      fi
      tail -c "$max_bytes" "$src" | LC_ALL=C awk 'NR > 1'
    } | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$drop_chat" >"$dest_file"
  else
    collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" "$drop_chat" <"$src" >"$dest_file"
  fi
}

collect_logs() {
  setopt localtraps
  local dest="${1:-${HOME:-}/Desktop}"
  local name="Quake-II-Native-logs-$(date +%Y-%m-%d-%H%M)"
  local work
  work=$(mktemp -d "${TMPDIR:-/tmp}/q2m-collect.XXXXXX") || die "could not create temporary directory"
  trap "rm -rf -- ${(q)work}" EXIT
  trap "rm -rf -- ${(q)work}; exit 130" INT
  trap "rm -rf -- ${(q)work}; exit 143" TERM

  local out="$work/$name"
  mkdir -p "$out/logs" "$out/crash-reports"

  local diag_dir="${Q2M_DIAG_DIR:-${HOME:-}/Library/Logs/DiagnosticReports}"
  local skip_sys="${Q2M_COLLECT_SKIP_SYS:-0}"
  local cur_user="${Q2M_COLLECT_USER:-${USER:-}}"
  local id_user
  id_user=$(id -un 2>/dev/null || true)
  local full_name="${Q2M_COLLECT_FULLNAME:-}"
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
    [[ -z "${Q2M_COLLECT_HOSTNAME:-}" ]] || print -r -- "$Q2M_COLLECT_HOSTNAME"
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
    l !~ /^(admin|user|users|test|game|guest|root|home|apple|steam|shared|quake|quake2|q2pro|metal|native)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq >"$work/hosts"
  LC_ALL=C awk 'length($0) >= 4' "$work/hosts" >"$hosts_long"
  LC_ALL=C awk 'length($0) < 4' "$work/hosts" >"$hosts_short"

  local f
  for f in "$Q2M_LOG_DIR/q2-metal.log" "$Q2M_LOG_DIR/q2-metal.log.1" "$Q2M_LOG_DIR/q2-metal.log.2" "$Q2M_LOG_DIR/q2-metal.log.3" "$Q2M_LOG_DIR/q2-metal.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 20 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1
  done
  for f in "$Q2M_LOG_DIR/q2-flip-trace.log" "$Q2M_LOG_DIR/q2-flip-trace.log.1" "$Q2M_LOG_DIR/q2-flip-trace.log.2" "$Q2M_LOG_DIR/q2-flip-trace.log.3" "$Q2M_LOG_DIR/q2-flip-trace.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 5 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0
  done
  collect_add_log "$Q2M_HOME/baseq2/logs/console.log" "$out/logs/console.log" 5000000 0 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1

  [[ ! -f "$Q2M_PREFS_CONF" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$Q2M_PREFS_CONF" >"$out/prefs.conf"
  [[ ! -f "$Q2M_SOURCE_CONF" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$Q2M_SOURCE_CONF" >"$out/source.conf"
  local ver_file=""
  if [[ -f "$Q2M_APP_RES/VERSION" ]]; then
    ver_file="$Q2M_APP_RES/VERSION"
    collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$ver_file" >"$out/VERSION"
  fi
  if [[ -f "$Q2M_APP_RES/launcher.conf" ]]; then
    collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$Q2M_APP_RES/launcher.conf" >"$out/launcher.conf"
  fi

  collect_graphics_settings | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/game-graphics-settings.txt"

  collect_crash_list "$diag_dir" >"$work/crash-list"
  : >"$work/crash-index"
  local kind payload zbase csz cts
  while IFS=$'\t' read -r kind payload; do
    case "$kind" in
      add)
        zbase=$(print -r -- "${payload:t}" | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0)
        collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$payload" >"$out/crash-reports/$zbase"
        csz=$(file_size "$payload")
        cts=$(file_mtime_human "$payload")
        print -r -- "  $zbase ($cts, $(((csz + 999) / 1000)) KB)" >>"$work/crash-index" ;;
      skip)
        print -r -- "  left out: $payload" >>"$work/crash-index" ;;
    esac
  done <"$work/crash-list"

  local plist="$Q2M_APP/Contents/Info.plist" d=$(data_dir)
  {
    print -r -- "Quake II Native logs, collected $(date '+%F %T %z')"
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
    print -r -- "Bundle: $([[ -d "$Q2M_APP" ]] && print present || print absent), exe=$([[ -x "$Q2M_BIN/q2pro" ]] && print yes || print no), launch=$([[ -x "$Q2M_BIN/launch" ]] && print yes || print no), metallib=$([[ -f "$Q2M_APP_RES/q2pro.metallib" ]] && print yes || print no)"
    print -r -- "Data: ready=$(has_data "$Q2M_CURRENT" && print 1 || print 0), source=$(conf_get source), label=$(conf_get source_label), extras=$(list_complete_extras "$d")"
    print -r -- "Prefs: fps=$(pref_get fps), metal_hud=$(pref_get metal_hud), skip_launcher=$(pref_get skip_launcher), debug_logging=$(pref_get debug_logging)"
    if [[ "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
      if [[ -d "$Q2M_APP" ]]; then
        local cs
        if cs=$(codesign --verify --deep --strict "$Q2M_APP" 2>&1); then
          print -r -- "Signature (codesign --verify --deep --strict): valid"
        else
          print -r -- "Signature (codesign --verify --deep --strict): invalid: $(print -r -- "$cs" | head -5 | tr '\n' ' ')"
        fi
      fi
      local model brand mem_gb macos_ver macos_build
      model=$(sysctl -n hw.model 2>/dev/null || print unknown)
      brand=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || print unknown)
      mem_gb=$(sysctl -n hw.memsize 2>/dev/null | LC_ALL=C awk '{ printf "%d", $1 / 1073741824 }' || print ?)
      macos_ver=$(sw_vers -productVersion 2>/dev/null || print ?)
      macos_build=$(sw_vers -buildVersion 2>/dev/null || print ?)
      print -r -- "Mac: $model, $brand, ${mem_gb} GB, macOS $macos_ver ($macos_build)"
      print -r -- "Free space: $(df -h "${HOME:-/}" 2>/dev/null | LC_ALL=C awk 'NR == 2 { print $4 " of " $2 }' || print unknown)"
      print -r -- "Displays:"
      system_profiler SPDisplaysDataType 2>/dev/null | grep -iE '(Resolution|UI Looks like|Main Display|Refresh|Retina|Display Type)' || true
    else
      print -r -- "System probes: skipped (non-macOS or Q2M_COLLECT_SKIP_SYS=1)"
    fi
    if [[ -z "${Q2M_SCREEN_LIMIT:-}" ]]; then
      print -r -- "Display limit now: not known (Collect Logs ran without the app, which reads it)"
    else
      print -r -- "$Q2M_SCREEN_LIMIT" | LC_ALL=C awk '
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
  } 2>&1 | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/system.txt"

  : >"$work/leaks"
  local rel chk_chat
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    f="$out/$rel"
    chk_chat=0
    case "$rel" in
      logs/q2-metal.log|logs/q2-metal.log.[1-4]|logs/console.log) chk_chat=1 ;;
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
  mkdir -p "$dest" 2>/dev/null || true
  local zip_path="$dest/$name.zip"
  ( cd "$work" && zip -q -r -X "$name.zip" "$name" ) || die "could not create log zip"
  if ! mv -f "$work/$name.zip" "$zip_path" 2>/dev/null; then
    local fallback="$Q2M_LOG_DIR"
    if [[ -z "${Q2M_LOGS:-}" && -z "${QOM_LOGS:-}" && -z "${QL_LOGS:-}" && "$UNAME_S" == Darwin ]]; then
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

show_status() {
  print -r -- "work=$Q2M_WORK"
  print -r -- "src=$Q2M_SRC"
  print -r -- "build=$Q2M_BUILD"
  print -r -- "app=$Q2M_APP"
  print -r -- "store=$Q2M_STORE"
  print -r -- "home=$Q2M_HOME"
  print -r -- "built=$([[ -x "$Q2M_BUILD/q2pro" ]] && print 1 || print 0)"
  print -r -- "bundled=$([[ -x "$Q2M_BIN/launch" && -x "$Q2M_BIN/q2pro" && -f "$Q2M_APP_RES/launcher.conf" ]] && print 1 || print 0)"
  print -r -- "running=$(q2pro_running && print 1 || print 0)"
  print -r -- "sdl2=$([[ -f "$Q2M_SDL/lib/libSDL2.a" ]] && print 1 || print 0)"
  local d="$(data_dir)"
  print -r -- "data=${d:-none}"
  print -r -- "logs=$Q2M_LOG_DIR"
}

show_logs() {
  mkdir -p "$Q2M_LOG_DIR"
  local -a files=("$Q2M_LOG_DIR"/q2-metal*.log(N))
  (( $#files )) || die "no q2-metal logs in $Q2M_LOG_DIR"
  tail -n 60 "${files[@]}"
}

verify_step() {
  print -r -- "${(q+)@}"
  (( dry )) || "$@"
}

verify_auto() {
  local base=$1 changed f delta fork
  fork=$(git merge-base -- "$base" HEAD) || die "verify: cannot resolve base $base"
  changed=$(
    git diff --no-renames --name-only "$fork" HEAD -- &&
    git diff --no-renames --name-only --cached -- &&
    git diff --no-renames --name-only -- &&
    git ls-files --others --exclude-standard
  )
  for f in "${(@f)changed}"; do
    case "$f" in
      q2mtl/*|patches/q2pro-metal/0005-local-dm-bots.patch) scopes+=(source validator renderer bots) ;;
      patches/q2pro-metal/*) scopes+=(source renderer) ;;
      scripts/test-q2-metal-validator.zsh) scopes+=(validator) ;;
      scripts/(test-q2-metal-source|check-q2m-*).zsh) scopes+=(source) ;;
      app/Resources/Art/*|../shared/applauncher/applauncher*) scopes+=(launcher bundle) ;;
      app/*|../shared/kit/*) scopes+=(launcher) ;;
      scripts/(test-q2-metal-bundle|common|platform).zsh) scopes+=(bundle) ;;
      assets/q2-hud/*|scripts/gen-q2-hud.py) scopes+=(bundle release) ;;
      scripts/(release*|test-release.zsh|export-public.zsh)|release/*) scopes+=(bundle release) ;;
      scripts/q2-metal.zsh)
        scopes+=(source bundle)
        delta=$(git diff -U0 "$fork" HEAD -- "$f" && git diff -U0 --cached -- "$f" && git diff -U0 -- "$f")
        if [[ "$delta" == *(run_bot_check|bot-check)* ]]; then scopes+=(bots); fi
        if [[ "$delta" == *(build_q2pro|build_sdl2|compile_sdl2|build_openal|compile_openal|fetch_q2pro|prefix_map_flags|enable_ccache|CFLAGS|Q2PRO_COMMIT=|SDL2_VERSION=|OPENAL_VERSION=|OPENAL_SHA256=)* ]]; then
          scopes+=(renderer)
        fi ;;
      docs/*|*.md|'') ;;
      *) scopes=(full); return ;;
    esac
  done
  (( $#scopes )) || scopes=(docs)
}

verify() {
  cd "$ROOT"
  local dry=0 base=origin/quake/q2-metal area
  local -aU scopes=()
  while (( $# )); do
    case "$1" in
      --scope)
        shift
        [[ $# -gt 0 && "$1" != -* ]] || die "verify: missing scope"
        while (( $# )) && [[ "$1" != -* ]]; do
          scopes+=("${(@s:,:)1}")
          shift
        done ;;
      --base) base=${2:?verify: missing base}; shift 2 ;;
      --dry-run) dry=1; shift ;;
      *) die "verify: unknown option $1" ;;
    esac
  done
  (( $#scopes )) || scopes=(full)
  if [[ "$scopes" == auto ]]; then
    scopes=()
    verify_auto "$base"
  fi
  for area in "$scopes[@]"; do
    case "$area" in
      full|docs|source|validator|renderer|bots|launcher|bundle|release) ;;
      *) die "verify: unknown scope $area" ;;
    esac
  done
  say "verify scopes: $scopes"
  local full=${scopes[(Ie)full]} renderer=${scopes[(Ie)renderer]} bots=${scopes[(Ie)bots]}
  local bundle=${scopes[(Ie)bundle]} mac=0 driver=scripts/q2-metal.zsh
  [[ "$UNAME_S" != Darwin ]] || mac=1
  if (( full || renderer || bots || (mac && bundle) )); then
    verify_step "$driver" build --no-install
    verify_step "$driver" audit
  elif (( ${scopes[(Ie)source]} )); then
    verify_step "$driver" fetch
  fi
  if (( full || ${scopes[(Ie)source]} || ${scopes[(Ie)docs]} )); then
    verify_step zsh scripts/test-q2-metal-source.zsh "$Q2M_SRC"
    if (( full || ${scopes[(Ie)source]} )); then
      verify_step zsh scripts/check-q2m-forks.zsh "$Q2M_SRC"
      verify_step zsh scripts/check-q2m-shaders.zsh
    fi
  fi
  if (( full || ${scopes[(Ie)validator]} )); then
    verify_step zsh scripts/test-q2-metal-validator.zsh
  fi
  if (( full || renderer || bots )); then
    verify_step "$driver" demo
  fi
  if (( full || renderer )); then
    local map size
    local -a sizes=(1280x720) maps=(demo1 demo2)
    if (( mac )); then
      verify_step "$driver" shadercheck
      verify_step env MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1 "$driver" smoke
      sizes+=(3840x2160)
      maps+=(menu)
    elif (( full )); then
      verify_step env Q2M_STATS=200 SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$driver" timedemo q2demo1
      verify_step "$driver" soak
      verify_step zsh scripts/check-q2m-shaders.zsh --keys "$Q2M_WORK/keys.log"
    fi
    for map in "$maps[@]"; do
      for size in "$sizes[@]"; do
        verify_step "$driver" shot "$map" "$size"
      done
    done
    verify_step "$driver" pacing-check
    verify_step "$driver" fog-check demo1
    verify_step "$driver" entity-check demo1
    verify_step "$driver" feature-check demo1
    verify_step "$driver" restart-test 20
  fi
  if (( full || bots )); then verify_step "$driver" bot-check; fi
  if (( mac && (full || ${scopes[(Ie)launcher]}) )); then
    verify_step zsh app/build.zsh --render "$Q2M_WORK/firststart-renders"
    verify_step zsh app/test-handover.zsh
  fi
  if (( full || bundle )); then
    if (( mac )); then verify_step "$driver" install --fast; fi
    verify_step zsh scripts/test-q2-metal-bundle.zsh
  fi
  if (( full || ${scopes[(Ie)release]} )); then
    [[ ! -f scripts/export-public.zsh ]] || verify_step zsh scripts/test-release.zsh quake2-native
  fi
}

case "${1:-}" in
  verify)
    shift
    verify "$@" ;;
  fetch)
    fetch_q2pro ;;
  build)
    [[ $# == 1 || ( $# == 2 && $2 == --no-install ) ]] || die "usage: q2-metal.zsh build [--no-install]"
    fetch_q2pro
    compiler_cache=""
    enable_ccache
    build_sdl2
    build_q2pro
    audit_build
    [[ $# == 2 ]] || install_bundle build ;;
  install|bundle)
    [[ $# == 1 || ( $# == 2 && $2 == --fast ) ]] || die "usage: q2-metal.zsh install|bundle [--fast]"
    install_bundle "${2:-}" ;;
  bundle-conf)
    write_bundle ;;
  sync-hud)
    sync_home_hud ;;
  home)
    prepare_home ;;
  audit)
    audit_build ;;
  shadercheck)
    run_shadercheck ;;
  smoke)
    run_smoke ;;
  demo)
    claim_busy use-free
    trap 'rm -f "$Q2M_BUSY"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    fetch_demo ;;
  source)
    shift
    (( $# == 0 )) || die "usage: q2-metal.zsh source"
    data_status ;;
  use)
    shift
    use_source "$@" ;;
  import)
    shift
    cmd_import "$@" ;;
  check)
    shift
    [[ "${1:-}" == folder ]] || die "usage: q2-metal.zsh check folder <dir>"
    check_folder "${2:-}" ;;
  remove-depot-download)
    shift
    (( $# == 0 )) || die "usage: q2-metal.zsh remove-depot-download"
    cmd_remove_depot_download ;;
  prefs)
    shift
    cmd_prefs "$@" ;;
  set-fps)
    shift
    (( $# == 1 )) || die "usage: q2-metal.zsh set-fps 240|125|0"
    cmd_set_pref fps "$1" ;;
  set-hud)
    shift
    (( $# == 1 )) || die "usage: q2-metal.zsh set-hud 0|1"
    cmd_set_pref metal_hud "$1" ;;
  set-skip-launcher)
    shift
    (( $# == 1 )) || die "usage: q2-metal.zsh set-skip-launcher 0|1"
    cmd_set_pref skip_launcher "$1" ;;
  set-debug-logging)
    shift
    (( $# == 1 )) || die "usage: q2-metal.zsh set-debug-logging 0|1"
    cmd_set_pref debug_logging "$1" ;;
  import-config)
    shift
    (( $# <= 1 )) || die "usage: q2-metal.zsh import-config [dir]"
    import_config "${1:-}" ;;
  apply-defaults)
    shift
    [[ $# -le 1 && ${1-starter} == (default|starter) ]] || die "usage: q2-metal.zsh apply-defaults [default|starter]"
    cmd_apply_defaults "${1-starter}" ;;
  collect-logs)
    shift
    (( $# <= 1 )) || die "usage: q2-metal.zsh collect-logs [dest_dir]"
    collect_logs "${1:-}" ;;
  daily-check)
    shift
    daily_check "${1:-}" "${2:-}" ;;
  play)
    shift
    run_play "$@" ;;
  debug)
    shift
    run_debug "$@" ;;
  stop)
    stop_game ;;
  ab)
    shift
    run_ab "$@" ;;
  shot)
    shift
    run_shot "$@" ;;
  pacing-check)
    run_pacing_check ;;
  fog-check)
    shift
    run_fog_check "$@" ;;
  entity-check)
    shift
    run_entity_check "$@" ;;
  bot-check)
    run_bot_check ;;
  feature-check)
    shift
    run_feature_check "$@" ;;
  restart-test)
    shift
    run_restart_test "${1:-20}" ;;
  timedemo)
    shift
    run_timedemo "${1:-q2demo1}" ;;
  soak)
    run_soak ;;
  status)
    show_status ;;
  logs)
    show_logs ;;
  *)
    die "usage: q2-metal.zsh verify [--scope auto|full|areas...] [--base ref] [--dry-run] | fetch | build [--no-install] | install|bundle [--fast] | bundle-conf | home | audit | shadercheck | smoke | demo | source | use depot|steam|free|folder <dir>|none | import [depot|steam|free|folder <dir>|extras [dir]|<dir>] | check folder <dir> | remove-depot-download | prefs [get [key] | set key=val ...] | set-fps | set-hud | set-skip-launcher | set-debug-logging | import-config [dir] | apply-defaults [default|starter] | collect-logs [dest_dir] | daily-check <stamp> <prog> | play [args] | debug [args] | stop | ab [options] | shot [menu|<map>] [WxH] | pacing-check | fog-check [map] [WxH] | entity-check [map] [WxH] | bot-check | feature-check [map] | restart-test [N] | timedemo [name] | soak | status | logs" ;;
esac
