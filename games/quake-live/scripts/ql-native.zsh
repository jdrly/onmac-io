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

QLN_WORK="${QLN_WORK:-$WORK/ql-native}"
QLN_SRC="${QLN_SRC:-$QLN_WORK/src/ioquakezero}"
QLN_BUILD="$QLN_WORK/build"
QLN_CACHE_DIR="${${QLN_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/ql-on-mac}:A}"
typeset -a make_cc=()
QLN_RELEASE=0
if [[ -z "${QLN_APP_VERSION:-}" && -f "$ROOT/scripts/release/quakelive-native.zsh" ]]; then
  QLN_APP_VERSION=$(sed -n 's/^APP_VERSION=//p' "$ROOT/scripts/release/quakelive-native.zsh" | head -1)
fi
QLN_APP_VERSION="${QLN_APP_VERSION:-1.0.0}"
if [[ "${QLN_BUNDLE:-}" == app ]]; then
  QLN_BUNDLE=shared QLN_RELEASE=1
  QLN_BUNDLE_ID="${QLN_BUNDLE_ID:-cz.jandrly.quakeliveonmac}"
  QLN_BUNDLE_NAME="${QLN_BUNDLE_NAME:-Quake Live Native}"
  QLN_APP="${QLN_APP:-$QLN_WORK/dist/$QLN_BUNDLE_NAME.app}"
  [[ "$QLN_APP_VERSION" == <->.<->.<-> ]] || { print -r -- "[ql-native] QLN_APP_VERSION is not a version (1.0.0): '$QLN_APP_VERSION'" >&2; exit 1; }
fi
if [[ "${QLN_BUNDLE:-}" == pack ]]; then
  QLN_BUNDLE=shared QLN_FIRSTSTART=0 QLN_FEED_URL="" QLN_ED_PUBLIC_KEY=""
  QLN_BUNDLE_ID="${QLN_BUNDLE_ID:-cz.jandrly.quakeonmac.quakelive.pack}"
fi
QLN_APP="${${QLN_APP:-$QLN_WORK/QuakeLive.app}:A}"
QLN_BUNDLE_ID="${QLN_BUNDLE_ID:-cz.jandrly.quakeonmac.quakelive}"
QLN_BUNDLE_NAME="${QLN_BUNDLE_NAME:-Quake Live Native}"
QLN_HOME="${QLN_HOME:-$QLN_WORK/home}"
QLN_OFFSCREEN_HOME="$QLN_WORK/offscreen"
QLN_FPS="${QLN_FPS:-$QL_FPS}"
QLN_SIGN_IDENTITY="${QLN_SIGN_IDENTITY:--}"
QLN_ENTITLEMENTS="${QLN_ENTITLEMENTS:-$ROOT/scripts/release/quakelive-native.entitlements.plist}"
QLN_STORE="${QLN_STORE:-$QLN_WORK/data}"

UNAME_S="$(uname -s)"
case "$(uname -m)" in
  arm64|aarch64) QLN_ARCH=arm64 ;;
  x86_64|amd64)  QLN_ARCH=x86_64 ;;
  *)             QLN_ARCH="$(uname -m)" ;;
esac

if [[ "$UNAME_S" == Darwin ]]; then
  QLN_PLATFORM=darwin
  QLN_SHLIBEXT=dylib
  QLN_BIN="$QLN_APP/Contents/MacOS"
  QLN_APP_RES="$QLN_APP/Contents/Resources"
  LAUNCHER_ARCH="-arch arm64"
  QLN_JOBS="${QLN_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || print 4)}"
  QLN_NICE=()
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
else
  QLN_PLATFORM=linux
  QLN_SHLIBEXT=so
  QLN_BIN="$QLN_WORK/bin"
  QLN_APP_RES="$QLN_BIN"
  LAUNCHER_ARCH=""
  QLN_JOBS="${QLN_JOBS:-4}"
  QLN_NICE=(nice -n 19)
fi

QLN_EXE="ioquakelive.$QLN_ARCH"
QLN_REF="metal$QLN_ARCH.$QLN_SHLIBEXT"

IOQL_URL=https://github.com/foressssst/ioquakezero
IOQL_COMMIT=f38a5be12db770c7eac12105a776bd6c37aa4b08
IOQL_SDL3_COMMIT=fa2c02bb6e21974a89ea9824bc53c9932abe5f9c
IOQL_OGG_COMMIT=e1774cd77f471443541596e09078e78fdc342e4f
IOQL_VORBIS_COMMIT=0657aee69dec8508a0011f47f3b69d7538e9d262

say() { print -r -- "[ql-native] $*"; }
die() { print -r -- "[ql-native] $*" >&2; exit 1; }

QLN_DEPOT_COPY="$QLN_STORE/depot"
QLN_STEAM_COPY="$QLN_STORE/steam"
QLN_IMPORTED="$QLN_STORE/imported"
QLN_CURRENT="$QLN_STORE/current"
QLN_SOURCE_CONF="$QLN_STORE/source.conf"
QLN_CONFIG_CONF="$QLN_WORK/config.conf"
QLN_PREFS_CONF="$QLN_WORK/prefs.conf"
QLN_BUSY="$QLN_STORE/busy"
QLN_STEAM_DEPOT="${QLN_STEAM_DEPOT:-}"
if (( ! ${+QLN_STEAM_QL_DIR} )); then
  QLN_STEAM_QL_DIR="${HOME:+$HOME/Library/Application Support/Steam/steamapps/common/Quake Live}"
fi
QLN_STEAM_MANIFEST="$STEAM_DIR/steamapps/appmanifest_$QL_APPID.acf"
QLN_PAK00_SIZE=962052238

setopt extendedglob
zmodload -F zsh/stat b:zstat 2>/dev/null || true

file_size() { [[ -f "$1" ]] && wc -c <"$1" | tr -d ' ' || print 0; }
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
conf_get() { kv_get "$QLN_SOURCE_CONF" "$1"; }
conf_set() { kv_set "$QLN_SOURCE_CONF" "$1" "$2"; }

origin_dir_from_pak() {
  local pakdir=${1:h:A}
  if [[ "${(L)pakdir:t}" == baseq3 ]]; then
    print -r -- "${pakdir:h}"
  else
    print -r -- "$pakdir"
  fi
}

bottle_source_label() {
  local p=${1:-} fallback=${2:-Existing Quake Live bottle} rest=""
  case "$p" in
    */CrossOver/Bottles/*)
      rest=${p#*/CrossOver/Bottles/}
      rest=${rest%%/*}
      [[ -n "$rest" ]] && print -r -- "CrossOver ($rest)" || print -r -- "CrossOver" ;;
    *"/QL on Mac/bottle"*)
      print -r -- "Previous QL on Mac install" ;;
    *"/Quakes on Mac/bottle"*)
      print -r -- "Quakes on Mac bottle" ;;
    *"/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_282440/"*|*"/Steam/steamapps/content/app_282440/"*|*"/Steam/steamapps/common/Quake Live"*)
      if [[ "$p" == *"/drive_c/"* ]]; then
        print -r -- "$fallback"
      else
        print -r -- "Steam (macOS)"
      fi ;;
    *)
      print -r -- "$fallback" ;;
  esac
}

pref_default() {
  case "$1" in
    metal_hud)     print -r -- 0 ;;
    fps)           print -r -- config ;;
    skip_launcher) print -r -- 0 ;;
    debug_logging) print -r -- 0 ;;
    *)             return 1 ;;
  esac
}
pref_valid() {
  case "$1" in
    metal_hud|skip_launcher|debug_logging) [[ "$2" == (0|1) ]] ;;
    fps)                                   [[ "$2" == (config|125|250) ]] ;;
    *)                                     return 1 ;;
  esac
}
pref_get() {
  local key=$1 val
  pref_default "$key" >/dev/null || die "unknown preference key: $key (expected metal_hud, fps, skip_launcher, or debug_logging)"
  val=$(kv_get "$QLN_PREFS_CONF" "$key")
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
        print -r -- "metal_hud=$(pref_get metal_hud)"
        print -r -- "fps=$(pref_get fps)"
        print -r -- "skip_launcher=$(pref_get skip_launcher)"
        print -r -- "debug_logging=$(pref_get debug_logging)"
      elif (( $# == 1 )); then
        pref_get "$1"
      else
        die "usage: ql-native.zsh prefs [get [key] | set key=val ...]"
      fi ;;
    set)
      (( $# >= 1 )) || die "usage: ql-native.zsh prefs set key=val ..."
      if (( $# == 2 )) && [[ "$1" != *=* ]]; then
        keys=("$1"); vals=("$2")
      else
        for arg in "$@"; do
          [[ "$arg" == *=* ]] || die "usage: ql-native.zsh prefs set key=val ..."
          keys+=("${arg%%=*}")
          vals+=("${arg#*=}")
        done
      fi
      for (( i = 1; i <= $#keys; i++ )); do
        k=$keys[i]; v=$vals[i]
        pref_default "$k" >/dev/null || die "unknown preference key: $k (expected metal_hud, fps, skip_launcher, or debug_logging)"
        pref_valid "$k" "$v" || die "invalid value '$v' for preference $k"
      done
      for (( i = 1; i <= $#keys; i++ )); do
        kv_set "$QLN_PREFS_CONF" "$keys[i]" "$vals[i]"
      done ;;
    *)
      die "usage: ql-native.zsh prefs [get [key] | set key=val ...]" ;;
  esac
}
has_data() {
  [[ -n "$1" && -f "$1/baseq3/pak00.pk3" && "$(file_size "$1/baseq3/pak00.pk3")" == "$QLN_PAK00_SIZE" ]]
}
find_pak00() {
  local d=${1%/} f
  if [[ -f "$d" && "${(L)d:t}" == pak00.pk3 ]]; then
    print -r -- "$d"; return 0
  fi
  [[ -d "$d" ]] || return 0
  for f in "$d"/(#i)pak00.pk3(N.) "$d"/(#i)baseq3/(#i)pak00.pk3(N.); do
    print -r -- "$f"; return 0
  done
  return 0
}
find_bin_pk3() {
  local pakdir=${1:h:A} f
  for f in "${pakdir%/}"/(#i)bin.pk3(N.); do
    print -r -- "$f"; return 0
  done
  return 0
}
find_web_pak() {
  local pakdir=${1:h:A} search f
  if [[ "${(L)pakdir:t}" == baseq3 ]]; then
    search=${pakdir:h}
  else
    search=$pakdir
  fi
  for f in "${search%/}"/(#i)web.pak(N.); do
    print -r -- "$f"; return 0
  done
  return 0
}

extra_bottles() {
  local -a list=()
  local b seen="${BOTTLE:A}"
  if (( ${+QLN_EXTRA_BOTTLES} )); then
    [[ -z "$QLN_EXTRA_BOTTLES" ]] || list=("${(@s.:.)QLN_EXTRA_BOTTLES}")
  elif [[ -n "${QOM_ROOT:-}" ]]; then
    list=("$QOM_ROOT/old/QL on Mac/bottle")
  elif [[ -n "${HOME:-}" ]]; then
    list=(
      "$HOME/Library/Application Support/Quakes on Mac/bottle"
      "$HOME/Library/Application Support/QL on Mac/bottle"
    )
    local xo
    for xo in "$HOME/Library/Application Support/CrossOver/Bottles"/*(N/); do
      list+=("$xo")
    done
  fi
  for b in $list; do
    [[ -n "$b" && -d "$b" ]] || continue
    [[ "${b:A}" != "$seen" ]] || continue
    print -r -- "$b"
  done
}

bottle_ql_ready() {
  local b=$1 s g m flags
  s="$b/drive_c/Program Files (x86)/Steam"
  g="$s/steamapps/common/Quake Live"
  m="$s/steamapps/appmanifest_$QL_APPID.acf"
  if [[ -f "$m" ]]; then
    flags=$(sed -n 's/^[[:space:]]*"StateFlags"[[:space:]]*"\([0-9]*\)".*/\1/p' "$m" | head -1)
    (( (${flags:-0} & 4) )) && has_data "$g" && { print -r -- "$g"; return 0; }
    return 1
  fi
  has_data "$g" && { print -r -- "$g"; return 0; }
  return 1
}

depot_has_temp_files() {
  local d=$1 f
  for f in "$d"/*.(#i)(part|tmp|download)(N.) "$d"/(#i)baseq3/*.(#i)(part|tmp|download)(N.); do
    return 0
  done
  return 1
}

zip_complete() {
  local f=$1
  [[ -f "$f" ]] || return 1
  (( $(file_size "$f") >= 22 )) || return 1
  [[ "$(LC_ALL=C head -c 4 "$f" 2>/dev/null)" == $'PK\x03\x04' ]] || return 1
  [[ -n "$(LC_ALL=C tail -c 65557 "$f" 2>/dev/null | LC_ALL=C grep -a -o -F $'PK\x05\x06' || true)" ]]
}

probe_depot_dir() {
  local d=$1 pak="" bin="" web="" f
  DEPOT_IS=absent DEPOT_PAK_OK=0 DEPOT_PAK_BYTES=0 DEPOT_PAK_MTIME=0
  DEPOT_BINPK3_OK=0 DEPOT_BINPK3_BYTES=0 DEPOT_WEBPAK_BYTES=0 DEPOT_HAS_TEMP=0
  [[ -n "$d" && -d "$d" ]] || return 1
  pak=$(find_pak00 "$d")
  if [[ -n "$pak" ]]; then
    DEPOT_PAK_BYTES=$(file_size "$pak")
    DEPOT_PAK_MTIME=$(file_mtime "$pak")
    bin=$(find_bin_pk3 "$pak")
    web=$(find_web_pak "$pak")
  else
    for f in "$d"/(#i)baseq3/(#i)bin.pk3(N.) "$d"/(#i)bin.pk3(N.); do
      bin=$f; break
    done
    for f in "$d"/(#i)web.pak(N.); do
      web=$f; break
    done
  fi
  [[ -z "$bin" ]] || DEPOT_BINPK3_BYTES=$(file_size "$bin")
  [[ -z "$web" ]] || DEPOT_WEBPAK_BYTES=$(file_size "$web")
  if depot_has_temp_files "$d"; then
    DEPOT_HAS_TEMP=1
  else
    if [[ "$DEPOT_PAK_BYTES" == "$QLN_PAK00_SIZE" ]] && zip_complete "$pak"; then
      DEPOT_PAK_OK=1
    fi
    if (( DEPOT_BINPK3_BYTES > 0 )) && zip_complete "$bin"; then
      DEPOT_BINPK3_OK=1
    fi
  fi
  if (( DEPOT_PAK_OK && DEPOT_BINPK3_OK )); then
    DEPOT_IS=found
  elif (( DEPOT_PAK_BYTES > 0 || DEPOT_BINPK3_BYTES > 0 || DEPOT_WEBPAK_BYTES > 0 || DEPOT_HAS_TEMP )); then
    DEPOT_IS=downloading
  fi
  return 0
}

resolve_steam_depot() {
  if [[ -n "$QLN_STEAM_DEPOT" ]]; then
    print -r -- "$QLN_STEAM_DEPOT"
    return 0
  fi
  [[ -n "${HOME:-}" ]] || { print -r -- ""; return 0; }
  local appbundle="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_282440/depot_282441"
  local legacy="$HOME/Library/Application Support/Steam/steamapps/content/app_282440/depot_282441"
  local -a candidates=("$appbundle" "$legacy")
  local cand best=""
  local -i best_rank=-1 best_score=-1 rank score
  local DEPOT_IS DEPOT_PAK_OK DEPOT_PAK_BYTES DEPOT_PAK_MTIME DEPOT_BINPK3_OK DEPOT_BINPK3_BYTES DEPOT_WEBPAK_BYTES DEPOT_HAS_TEMP
  for cand in "${candidates[@]}"; do
    probe_depot_dir "$cand" || continue
    if (( DEPOT_PAK_OK && DEPOT_BINPK3_OK )); then
      rank=3; score=$DEPOT_PAK_MTIME
    elif (( DEPOT_PAK_OK )); then
      rank=2; score=$DEPOT_PAK_MTIME
    elif [[ "$DEPOT_IS" == downloading ]]; then
      rank=1; score=$(( DEPOT_PAK_BYTES + DEPOT_BINPK3_BYTES + DEPOT_WEBPAK_BYTES ))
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

depot_state() {
  DEPOT_DIR=$(resolve_steam_depot)
  probe_depot_dir "$DEPOT_DIR" || true
}

steam_state() {
  local flags b g
  STEAM_IN_BOTTLE=1 STEAM_FOUND_DIR=""
  if [[ -f "$QLN_STEAM_MANIFEST" ]]; then
    flags=$(sed -n 's/^[[:space:]]*"StateFlags"[[:space:]]*"\([0-9]*\)".*/\1/p' "$QLN_STEAM_MANIFEST" | head -1)
    if (( (${flags:-0} & 4) )) && has_data "$QL_DIR"; then STEAM_IS=found STEAM_FOUND_DIR="$QL_DIR"; return 0; fi
  elif has_data "$QL_DIR"; then STEAM_IS=found STEAM_FOUND_DIR="$QL_DIR"; return 0
  fi
  for b in ${(f)"$(extra_bottles)"}; do
    [[ -n "$b" ]] || continue
    if g=$(bottle_ql_ready "$b"); then STEAM_IS=found STEAM_FOUND_DIR="$g"; return 0; fi
  done
  STEAM_IN_BOTTLE=0
  if has_data "$QLN_STEAM_COPY"; then STEAM_IS=found STEAM_FOUND_DIR="$QLN_STEAM_COPY"; return 0; fi
  STEAM_IS=absent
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
    depot)  print -r -- "$QLN_DEPOT_COPY" ;;
    steam)  print -r -- "$QLN_STEAM_COPY" ;;
    folder) print -r -- "$QLN_IMPORTED" ;;
  esac
}

data_dir() {
  local d b g chosen=$(conf_get source)
  if [[ -n "${QLN_DATA:-}" ]]; then has_data "$QLN_DATA" && print -r -- "$QLN_DATA"; return 0; fi
  if [[ -n "$chosen" ]]; then d=$(source_dir "$chosen"); has_data "$d" && print -r -- "$d"; return 0; fi
  if has_data "$QLN_DEPOT_COPY"; then print -r -- "$QLN_DEPOT_COPY"; return 0; fi
  if has_data "$QLN_STEAM_COPY"; then print -r -- "$QLN_STEAM_COPY"; return 0; fi
  if has_data "$QLN_IMPORTED"; then print -r -- "$QLN_IMPORTED"; return 0; fi
  if g=$(bottle_ql_ready "$BOTTLE"); then print -r -- "$g"; return 0; fi
  for b in ${(f)"$(extra_bottles)"}; do
    [[ -n "$b" ]] || continue
    if g=$(bottle_ql_ready "$b"); then print -r -- "$g"; return 0; fi
  done
  return 0
}
need_data() {
  DATA=$(data_dir)
  [[ -n "$DATA" ]] || die "no Quake Live pak00.pk3 found: scripts/ql-native.zsh source; scripts/ql-native.zsh use depot | use steam | use folder <dir>"
}
busy_now() {
  local what pid
  [[ -f "$QLN_BUSY" ]] || return 0
  read -r what pid <"$QLN_BUSY" || true
  [[ -n "${pid:-}" ]] && kill -0 "$pid" 2>/dev/null && print -r -- "$what"
  return 0
}
point_current() {
  mkdir -p "$QLN_STORE"
  rm -f "$QLN_CURRENT.new"
  ln -s "$1" "$QLN_CURRENT.new"
  if [[ "$UNAME_S" == Darwin ]]; then
    /bin/mv -f -h "$QLN_CURRENT.new" "$QLN_CURRENT" 2>/dev/null || true
  else
    mv -f -T "$QLN_CURRENT.new" "$QLN_CURRENT" 2>/dev/null || true
  fi
  if [[ -L "$QLN_CURRENT.new" || "$(readlink "$QLN_CURRENT" 2>/dev/null)" != "$1" ]]; then
    zmodload -F zsh/files b:zf_ln
    zf_ln -s -f -h "$1" "$QLN_CURRENT"
    rm -f "$QLN_CURRENT.new"
  fi
  [[ "$(readlink "$QLN_CURRENT")" == "$1" ]] || die "the link $QLN_CURRENT could not be set"
}

discover_config_in_root() {
  local root=$1 label=$2 skip=$3 cand resolved mtime
  local -a cfg=()
  [[ -n "$root" && -d "$root" ]] || return 0
  for cand in "$root"/[0-9]##/(#i)baseq3(N/) "$root"/(#i)baseq3(N/); do
    resolved=${cand:A}
    [[ "$resolved" != "$skip" ]] || continue
    [[ -z "${_CFG_SEEN[$resolved]:-}" ]] || continue
    _CFG_SEEN[$resolved]=1
    cfg=("$resolved"/(#i)qzconfig.cfg(N.[1]))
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
  local skip="${QLN_HOME:A}/baseq3"
  local -A _CFG_SEEN=()
  local -i _CFG_BEST_MTIME=-1
  local src_path=$(conf_get source_path) src_label=$(conf_get source_label) d b bql
  local -a cfgs=()

  if [[ -n "$src_path" && -d "$src_path" ]]; then
    discover_config_in_root "$src_path" "${src_label:-Existing Quake Live folder}" "$skip"
  fi
  d=$(data_dir)
  if [[ -n "$d" && -d "$d" ]] && [[ -z "$src_path" || "${d:A}" != "${src_path:A}" ]]; then
    discover_config_in_root "$d" "${src_label:-Existing Quake Live folder}" "$skip"
  fi
  if [[ -n "${QLN_STEAM_QL_DIR:-}" && -d "$QLN_STEAM_QL_DIR" ]]; then
    discover_config_in_root "$QLN_STEAM_QL_DIR" "Steam (macOS)" "$skip"
  fi
  if [[ -d "$QL_DIR" ]]; then
    discover_config_in_root "$QL_DIR" "$(bottle_source_label "$QL_DIR")" "$skip"
  fi
  for b in ${(f)"$(extra_bottles)"}; do
    [[ -n "$b" ]] || continue
    bql="$b/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live"
    [[ -d "$bql" ]] || continue
    discover_config_in_root "$bql" "$(bottle_source_label "$b")" "$skip"
  done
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
  local skip="${QLN_HOME:A}/baseq3"
  local -A _CFG_SEEN=()
  local -i _CFG_BEST_MTIME=-1
  DETECTED_CONFIG_DIR=""
  DETECTED_CONFIG_LABEL=""
  discover_config_in_root "$resolved" "" "$skip"
  if [[ -n "$DETECTED_CONFIG_DIR" ]]; then
    print -r -- "$DETECTED_CONFIG_DIR"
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

backup_config() {
  local dst="$1"
  local -a existing=("$dst"/*.(#i)cfg(ND-.) "$dst"/ui(N-/))
  if (( $#existing )); then
    local stamp backup
    local -i suffix=0
    stamp=$(date +%Y-%m-%d-%H%M%S) || die "could not date config backup"
    backup="$QLN_WORK/backups/config-$stamp"
    mkdir -p "$QLN_WORK/backups" || die "could not create config backup folder"
    until mkdir "$backup" 2>/dev/null; do
      [[ -e "$backup" || -L "$backup" ]] || die "could not create $backup"
      backup="$QLN_WORK/backups/config-$stamp-$(( ++suffix ))"
    done
    cp -RpH "${existing[@]}" "$backup/" || die "could not back up config to $backup"
    say "backed up existing config to $backup"
  fi
}

apply_defaults() {
  ioql_running && die "Quake Live is running. Close the game before changing its config."
  [[ -z "$(busy_now)" ]] || die "Another operation is still running. Wait for it to finish first."
  local dst="$QLN_HOME/baseq3" stage file src
  mkdir -p "$dst"
  for file in qzconfig.cfg repconfig.cfg autoexec.cfg; do
    [[ ! -L "$dst/$file" && ( ! -e "$dst/$file" || -f "$dst/$file" ) ]] || die "Cannot replace $file safely."
  done
  backup_config "$dst"
  stage=$(mktemp -d "$dst/.starter.XXXXXXXX") || die "Could not stage Starter Config."
  {
    cat >"$stage/defaults" <<'DEFAULTS'
seta in_mouse "2"
seta cl_mouseAccel "0"
seta m_filter "0"
seta cg_fov "110"
seta com_maxfps "250"
seta r_swapInterval "0"
seta r_picmip "0"
seta r_textureMode "GL_LINEAR_MIPMAP_LINEAR"
seta r_ext_max_anisotropy "16"
seta r_ext_multisample "4"
seta r_enableBloom "0"
seta cg_forceEnemyModel "keel"
seta cg_forceEnemySkin "bright"
seta cg_fullbright "0"
seta cg_enemyUpperColor "0x00FF00FF"
seta cg_enemyLowerColor "0x00FF00FF"
seta cg_enemyHeadColor "0x00FF00FF"
seta cg_hitBeep "2"
seta cg_drawFPS "0"
seta cg_drawGun "0"
seta cg_drawRewards "0"
DEFAULTS
    for file in qzconfig.cfg repconfig.cfg autoexec.cfg; do
      src="$dst/$file"
      [[ -f "$src" || "$file" == qzconfig.cfg ]] || continue
      [[ -f "$src" ]] || src=/dev/null
      LC_ALL=C awk -v file="$file" '
        NR == FNR { keys[tolower($2)] = 1; defaults[++n] = $0; next }
        {
          key = tolower($1)
          if (key == "seta" || key == "set") key = tolower($2)
          if (key in keys && $0 !~ /;/) next
          print
        }
        END { if (file == "qzconfig.cfg") for (i = 1; i <= n; i++) print defaults[i] }
      ' "$stage/defaults" "$src" >"$stage/$file" || die "Could not update $file."
    done
    for file in "$stage"/*.cfg(N); do
      cmp -s "$file" "$dst/${file:t}" || mv -f "$file" "$dst/" || die "Could not save ${file:t}."
    done
  } always {
    rm -rf "$stage"
  }
  kv_set "$QLN_CONFIG_CONF" config_source ""
  say "Applied Starter Config to $dst/qzconfig.cfg"
}

import_config() {
  local src_dir="" dst="$QLN_HOME/baseq3" f
  local -a cfgs=()
  ioql_running && die "Quake Live is running and would overwrite qzconfig.cfg on exit: stop it first"
  if [[ -n "${1:-}" ]]; then
    src_dir=$(resolve_config_dir "$1")
  else
    discover_config
    [[ -n "$DETECTED_CONFIG_DIR" ]] || die "no Quake Live config found to import (pass a directory to import-config <dir>)"
    src_dir="$DETECTED_CONFIG_DIR"
  fi
  [[ "${src_dir:A}" != "${dst:A}" ]] || die "config source is already $dst"
  cfgs=("$src_dir"/*.(#i)cfg(N.))
  (( $#cfgs > 0 )) || die "no .cfg files found in $src_dir"
  mkdir -p "$dst"
  backup_config "$dst"
  for f in "${cfgs[@]}"; do
    cp -f "$f" "$dst/${f:t}" || die "could not copy ${f:t} from $src_dir"
  done
  if [[ -d "$src_dir/ui" ]]; then
    mkdir -p "$dst/ui"
    cp -R "$src_dir/ui/." "$dst/ui/" || die "could not copy ui/ from $src_dir"
  fi
  migrate_glmt_cfg || die "could not migrate legacy glmt cfg in $dst"
  kv_set "$QLN_CONFIG_CONF" config_source "$src_dir"
  say "imported $#cfgs config file(s) from $src_dir"
}

data_status() {
  local chosen=$(conf_get source) folder=$(conf_get folder) busy=$(busy_now) d ready=0 sz=0 webpak=0 binpk3=0
  local tried=$(conf_get folder_tried) imported_from=""
  local folder_state=none folder_message="" folder_webpak=0 folder_binpk3=0 copying=""
  local bottle_src="" in_use_path="" in_use_label="" home_cfg_present=no
  depot_state
  steam_state
  discover_config
  d=$(data_dir)
  if [[ -n "$d" ]]; then
    sz=$(file_size "$d/baseq3/pak00.pk3")
    [[ ! -f "$d/web.pak" ]] || webpak=1
    if [[ -f "$d/baseq3/bin.pk3" ]] && zip_complete "$d/baseq3/bin.pk3"; then binpk3=1; fi
  fi
  has_data "$QLN_CURRENT" && ready=1
  if [[ "$STEAM_IS" == found ]]; then
    if (( STEAM_IN_BOTTLE )); then
      bottle_src=$(bottle_source_label "$STEAM_FOUND_DIR")
    else
      bottle_src=$(conf_get steam_source_label)
      [[ -n "$bottle_src" ]] || bottle_src="Existing Quake Live bottle"
    fi
  fi
  if (( ready )); then
    in_use_path=$(conf_get source_path)
    in_use_label=$(conf_get source_label)
    [[ -n "$in_use_path" ]] || in_use_path="$d"
    if [[ -z "$in_use_label" ]]; then
      case "$chosen" in
        depot)  in_use_label="Steam (macOS)" ;;
        steam)  in_use_label="${bottle_src:-Existing Quake Live bottle}" ;;
        folder) in_use_label="Existing Quake Live folder" ;;
      esac
    fi
  fi
  [[ ! -f "$QLN_HOME/baseq3/qzconfig.cfg" ]] || home_cfg_present=yes

  has_data "$QLN_IMPORTED" && imported_from=$folder
  [[ "$busy" != use-folder ]] || copying="$QLN_IMPORTED.new"
  [[ "$busy" != use-steam ]] || copying="$QLN_STEAM_COPY.new"
  [[ "$busy" != use-depot ]] || copying="$QLN_DEPOT_COPY.new"
  if [[ "$busy" == use-folder ]]; then folder_state=importing; folder=${tried:-$folder}
  elif [[ -n "$(conf_get folder_error)" ]]; then folder_state=missing folder_message=$(conf_get folder_error) folder=$tried
  elif has_data "$QLN_IMPORTED"; then
    folder_state=ok
    [[ ! -f "$QLN_IMPORTED/web.pak" ]] || folder_webpak=1
    if [[ -f "$QLN_IMPORTED/baseq3/bin.pk3" ]] && zip_complete "$QLN_IMPORTED/baseq3/bin.pk3"; then
      folder_binpk3=1
      folder_message="pak00.pk3 and bin.pk3 found."
    else
      folder_message="pak00.pk3 found (no baseq3/bin.pk3; sv_pure 1 public servers require it)."
    fi
  else folder=""
  fi

  print -r -- "ready=$ready"
  print -r -- "source=$chosen"
  print -r -- "data=$d"
  print -r -- "data_size=$sz"
  print -r -- "data_webpak=$webpak"
  print -r -- "data_binpk3=$binpk3"
  print -r -- "in_use_path=$in_use_path"
  print -r -- "in_use_label=$in_use_label"
  print -r -- "depot=$DEPOT_IS"
  print -r -- "depot_dir=$DEPOT_DIR"
  print -r -- "depot_pak_bytes=$DEPOT_PAK_BYTES"
  print -r -- "depot_pak_total=$QLN_PAK00_SIZE"
  print -r -- "depot_binpk3=$DEPOT_BINPK3_OK"
  print -r -- "depot_binpk3_bytes=$DEPOT_BINPK3_BYTES"
  print -r -- "depot_webpak_bytes=$DEPOT_WEBPAK_BYTES"
  print -r -- "depot_copied=$( has_data "$QLN_DEPOT_COPY" && print 1 || print 0 )"
  print -r -- "depot_message=$(conf_get depot_error)"
  print -r -- "steam=$STEAM_IS"
  print -r -- "steam_dir=$STEAM_FOUND_DIR"
  print -r -- "bottle_source=$bottle_src"
  print -r -- "steam_copied=$( has_data "$QLN_STEAM_COPY" && print 1 || print 0 )"
  print -r -- "steam_message=$(conf_get steam_error)"
  print -r -- "steam_app=$(steam_app_state)"
  print -r -- "folder=$folder"
  print -r -- "folder_state=$folder_state"
  print -r -- "folder_message=$folder_message"
  print -r -- "folder_webpak=$folder_webpak"
  print -r -- "folder_binpk3=$folder_binpk3"
  print -r -- "imported_from=$imported_from"
  print -r -- "import_bytes=$( [[ -n "$copying" ]] && tree_bytes "$copying" || print 0 )"
  print -r -- "import_total=$( [[ -n "$copying" ]] && conf_get import_total || print 0 )"
  print -r -- "home_config_present=$home_cfg_present"
  print -r -- "home_config_dir=$QLN_HOME/baseq3"
  print -r -- "detected_config_dir=$DETECTED_CONFIG_DIR"
  print -r -- "detected_config_label=$DETECTED_CONFIG_LABEL"
  print -r -- "detected_config_count=$DETECTED_CONFIG_COUNT"
  print -r -- "imported_config_from=$(kv_get "$QLN_CONFIG_CONF" config_source)"
  print -r -- "pref_metal_hud=$(pref_get metal_hud)"
  print -r -- "pref_fps=$(pref_get fps)"
  print -r -- "pref_skip_launcher=$(pref_get skip_launcher)"
  print -r -- "pref_debug_logging=$(pref_get debug_logging)"
  print -r -- "busy=$busy"
}

copy_in() {
  if [[ "$UNAME_S" == Darwin ]]; then cp -c "$1" "$2" 2>/dev/null || cp "$1" "$2"
  else cp --reflink=auto "$1" "$2"; fi
}

folder_verdict() {
  local chosen=${1:A} copy sz
  VERDICT=ok MESSAGE="pak00.pk3 found."
  PAK=$(find_pak00 "$chosen")
  if [[ -z "$PAK" ]]; then VERDICT=missing MESSAGE="No pak00.pk3 in that folder."; return 0; fi
  local pakdir=${PAK:h:A}
  for copy in "$QLN_IMPORTED" "$QLN_STEAM_COPY" "$QLN_DEPOT_COPY"; do
    if [[ "$pakdir" == "${copy:A}/baseq3" || "$pakdir" == "${copy:A}.new/baseq3" ]]; then
      PAK="" VERDICT=missing MESSAGE="That folder is the copy already made."; return 0
    fi
  done
  sz=$(file_size "$PAK")
  if [[ "$sz" != "$QLN_PAK00_SIZE" ]]; then
    PAK="" VERDICT=missing MESSAGE="pak00.pk3 has the wrong size ($sz bytes; expected $QLN_PAK00_SIZE)."
    return 0
  fi
  return 0
}

check_folder() {
  [[ -n "${1:-}" ]] || die "usage: ql-native.zsh check folder <dir>"
  folder_verdict "$1"
  local has_web=0 has_bin=0 bin=""
  if [[ "$VERDICT" == ok ]]; then
    [[ -z "$(find_web_pak "$PAK")" ]] || has_web=1
    bin=$(find_bin_pk3 "$PAK")
    if [[ -n "$bin" ]] && zip_complete "$bin"; then
      has_bin=1
      MESSAGE="pak00.pk3 and bin.pk3 found."
    else
      MESSAGE="pak00.pk3 found (no baseq3/bin.pk3; sv_pure 1 public servers require it)."
    fi
  fi
  print -r -- "folder=${1:A}"
  print -r -- "folder_state=$VERDICT"
  print -r -- "folder_message=$MESSAGE"
  print -r -- "folder_webpak=$has_web"
  print -r -- "folder_binpk3=$has_bin"
}

copy_pak00() {
  local chosen=${1:A} to=$2 key=$3 skip_webpak=${4:-0} skip_binpk3=${5:-0} free webpak="" binpk3="" raw_bin=""
  local -i web_sz=0 bin_sz=0 total=$QLN_PAK00_SIZE
  local -a imported=()
  conf_set $key ""
  folder_verdict "$chosen"
  if [[ "$VERDICT" != ok ]]; then
    conf_set $key "$MESSAGE"
    say "$chosen: $MESSAGE (looked in it and in its baseq3)" >&2; return 1
  fi
  COPIED_ORIGIN=$(origin_dir_from_pak "$PAK")
  if (( ! skip_webpak )); then
    webpak=$(find_web_pak "$PAK")
  fi
  if (( ! skip_binpk3 )); then
    raw_bin=$(find_bin_pk3 "$PAK")
    if [[ -n "$raw_bin" ]]; then
      if zip_complete "$raw_bin"; then
        binpk3=$raw_bin
      else
        say "warning: ignoring incomplete baseq3/bin.pk3 (missing ZIP header/EOCD); sv_pure 1 public servers require a valid baseq3/bin.pk3"
      fi
    fi
  fi
  [[ -z "$webpak" ]] || web_sz=$(file_size "$webpak")
  [[ -z "$binpk3" ]] || bin_sz=$(file_size "$binpk3")
  total=$((QLN_PAK00_SIZE + bin_sz + web_sz))
  conf_set import_total $total
  mkdir -p "$QLN_STORE"
  free=$(df -Pk "$QLN_STORE" | awk 'NR == 2 { print $4 }')
  if (( free * 1024 < total )) && [[ "$(df -P "$QLN_STORE" | awk 'NR == 2 { print $1 }')" != "$(df -P "${PAK:h}" | awk 'NR == 2 { print $1 }')" ]]; then
    conf_set $key "Not enough room: $(((total + 500000) / 1000000)) MB are needed."
    say "not enough room in $QLN_STORE for $(((total + 500000) / 1000000)) MB" >&2; return 1
  fi
  say "cloning/copying pak00.pk3 ($(((QLN_PAK00_SIZE + 500000) / 1000000)) MB) from ${PAK:h}"
  rm -rf "$to.new"
  mkdir -p "$to.new/baseq3"
  if ! copy_in "$PAK" "$to.new/baseq3/pak00.pk3"; then
    rm -rf "$to.new"
    conf_set $key "pak00.pk3 could not be copied."
    say "$PAK does not copy" >&2; return 1
  fi
  imported=(pak00.pk3)
  if [[ -n "$binpk3" ]]; then
    say "cloning/copying bin.pk3 ($(((bin_sz + 512) / 1024)) KB) from ${binpk3:h}"
    if ! copy_in "$binpk3" "$to.new/baseq3/bin.pk3"; then
      rm -rf "$to.new"
      conf_set $key "bin.pk3 could not be copied."
      say "$binpk3 does not copy" >&2; return 1
    fi
    imported+=(bin.pk3)
  elif [[ -z "$raw_bin" ]]; then
    say "warning: baseq3/bin.pk3 not imported; offline play works, but sv_pure 1 public servers require baseq3/bin.pk3"
  fi
  if [[ -n "$webpak" ]]; then
    say "cloning/copying web.pak ($(((web_sz + 500000) / 1000000)) MB) from ${webpak:h}"
    if ! copy_in "$webpak" "$to.new/web.pak"; then
      rm -rf "$to.new"
      conf_set $key "web.pak could not be copied."
      say "$webpak does not copy" >&2; return 1
    fi
    imported+=(web.pak)
  fi
  rm -rf "$to"
  mv "$to.new" "$to"
  if ! has_data "$to" || [[ -n "$binpk3" && ! -f "$to/baseq3/bin.pk3" ]] || [[ -n "$webpak" && ! -f "$to/web.pak" ]]; then
    conf_set $key "The copy did not finish."
    say "the copy in $to is incomplete" >&2; return 1
  fi
  if (( $#imported > 1 )); then
    say "${(j:, :)imported} are in $to"
  else
    say "pak00.pk3 is in $to/baseq3/pak00.pk3"
  fi
}

import_folder() {
  local dir=$1 skip_webpak=${2:-0} skip_binpk3=${3:-0}
  conf_set folder_tried "${dir:A}"
  copy_pak00 "$dir" "$QLN_IMPORTED" folder_error "$skip_webpak" "$skip_binpk3" || return 1
  conf_set folder "${dir:A}"; conf_set folder_tried ""
}

use_source() {
  local what=${1:-} busy=$(busy_now) step="" skip_webpak=0 skip_binpk3=0 dir="" arg
  local origin_path="" origin_label=""
  COPIED_ORIGIN=""
  [[ -z "$busy" ]] || die "$busy is still running: wait for it (scripts/ql-native.zsh source), then again"
  shift 2>/dev/null || true
  case "$what" in
    depot)
      for arg in "$@"; do
        case "$arg" in
          --no-webpak) skip_webpak=1 ;;
          --no-binpk3) skip_binpk3=1 ;;
          *) die "usage: ql-native.zsh use depot [--no-webpak] [--no-binpk3] | use steam | use folder <dir> | use none" ;;
        esac
      done
      depot_state
      if [[ "$DEPOT_IS" == found ]] || (( skip_binpk3 && DEPOT_PAK_OK )); then
        if ! { has_data "$QLN_DEPOT_COPY" && ioql_running; }; then step=use-depot; fi
      elif has_data "$QLN_DEPOT_COPY"; then
        step=""
      elif (( DEPOT_PAK_OK && ! DEPOT_BINPK3_OK )); then
        die "native Steam depot 282441 is missing or still writing baseq3/bin.pk3 (required for sv_pure 1 public servers): wait for Steam to finish or pass --no-binpk3 for offline play"
      else
        die "native Steam depot 282441 is not ready (depot=$DEPOT_IS in $DEPOT_DIR): run download_depot 282440 282441 in macOS Steam console"
      fi
      ;;
    steam)
      (( $# == 0 )) || die "usage: ql-native.zsh use steam"
      steam_state
      [[ "$STEAM_IS" == found ]] || die "no Quake Live bottle found (steam=$STEAM_IS): use depot or use folder <dir>"
      if (( STEAM_IN_BOTTLE )) && ! { has_data "$QLN_STEAM_COPY" && ioql_running; }; then step=use-steam; fi
      ;;
    folder)
      dir=${1:-}
      [[ -n "$dir" ]] || die "usage: ql-native.zsh use folder <dir>"
      shift
      for arg in "$@"; do
        case "$arg" in
          --no-webpak) skip_webpak=1 ;;
          --no-binpk3) skip_binpk3=1 ;;
          *) die "usage: ql-native.zsh use folder <dir> [--no-webpak] [--no-binpk3]" ;;
        esac
      done
      [[ "$(conf_get source)" != folder ]] || ! ioql_running || die "Quake Live runs on the copy that would be replaced: stop it first"
      step=use-folder ;;
    none)
      conf_set source ""; conf_set source_path ""; conf_set source_label ""
      conf_set folder_error ""; conf_set folder_tried ""; conf_set depot_error ""; rm -f "$QLN_CURRENT"
      say "no source is chosen (the data that is there stays)"; return 0 ;;
    *) die "usage: ql-native.zsh use depot [--no-webpak] [--no-binpk3] | use steam | use folder <dir> | use none" ;;
  esac
  mkdir -p "$QLN_STORE"
  if [[ -n "$step" ]]; then
    print -r -- "$step $$" >"$QLN_BUSY"
    case "$what" in
      depot)  copy_pak00 "$DEPOT_DIR" "$QLN_DEPOT_COPY" depot_error "$skip_webpak" "$skip_binpk3" ;;
      steam)  copy_pak00 "$STEAM_FOUND_DIR" "$QLN_STEAM_COPY" steam_error ;;
      folder) import_folder "$dir" "$skip_webpak" "$skip_binpk3" ;;
    esac || { rm -f "$QLN_BUSY"; return 1; }
    rm -f "$QLN_BUSY"
  fi
  case "$what" in
    depot)
      if [[ -n "$step" ]]; then
        origin_path="${DEPOT_DIR:A}"
        conf_set depot_source_path "$origin_path"
      else
        origin_path=$(conf_get depot_source_path)
        [[ -n "$origin_path" ]] || origin_path="${DEPOT_DIR:+${DEPOT_DIR:A}}"
        [[ -n "$origin_path" ]] || origin_path="$QLN_DEPOT_COPY"
      fi
      origin_label="Steam (macOS)" ;;
    steam)
      if (( STEAM_IN_BOTTLE )); then
        origin_path="${STEAM_FOUND_DIR:A}"
        origin_label=$(bottle_source_label "$origin_path")
        conf_set steam_source_path "$origin_path"
        conf_set steam_source_label "$origin_label"
      else
        origin_path=$(conf_get steam_source_path)
        origin_label=$(conf_get steam_source_label)
        [[ -n "$origin_path" ]] || origin_path="$QLN_STEAM_COPY"
        [[ -n "$origin_label" ]] || origin_label="Existing Quake Live bottle"
      fi ;;
    folder)
      origin_path="${COPIED_ORIGIN:-${dir:A}}"
      origin_label=$(bottle_source_label "$origin_path" "Existing Quake Live folder") ;;
  esac
  [[ "$what" == folder ]] || { conf_set folder_error ""; conf_set folder_tried ""; }
  conf_set source "$what"
  conf_set source_path "$origin_path"
  conf_set source_label "$origin_label"
  point_current "$(source_dir "$what")"
  if [[ "${QLN_IMPORT_CONFIG:-0}" == 1 && ! -f "$QLN_HOME/baseq3/qzconfig.cfg" ]]; then
    discover_config
    [[ -z "$DETECTED_CONFIG_DIR" ]] || import_config "$DETECTED_CONFIG_DIR"
  fi
  say "Quake Live Native plays with $what ($(source_dir "$what")/baseq3/pak00.pk3)"
}

built() {
  [[ -x "$QLN_BIN/$QLN_EXE" && -f "$QLN_BIN/$QLN_REF" && \
     -f "$QLN_APP_RES/baseq3/qzbin.pk3" && -f "$QLN_APP_RES/baseq3/pak01.pk3" ]] || return 1
  [[ "$UNAME_S" != Darwin || -f "$QLN_APP_RES/renderermtl.metallib" ]]
}
need_built() { built || die "ioquakezero is not built: scripts/ql-native.zsh build"; }
ioql_running() { [[ -n "$(ps -axww -o command= 2>/dev/null | awk -v b="$QLN_BIN/$QLN_EXE" 'index($0, b) == 1' || true)" ]]; }

no_game() {
  local g=$(ps -axww -o command= 2>/dev/null | grep -i -E '^[a-z]:\\.*\\(quakelive_steam|quake4|quake2)\.exe( |$)' | head -1 || true)
  [[ -n "$g" ]] || g=$(ps -axww -o comm= 2>/dev/null | grep -E '/(q2pro|ezquake[^/]*|ioquakelive[^/]*)$' | head -1 || true)
  [[ -z "$g" ]] || die "a game runs (${g[1,80]}): this waits until it has ended. Run the command again then"
}

zmodload zsh/system
BUILD_LOCK="${QLN_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}"
LOCK_HELD=0
LOCK_PID=0
acquire_lock() {
  [[ "$UNAME_S" == Darwin || -n "${QLN_BUILD_LOCK:-}" ]] || return 0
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
CACHE_LOCK=
CACHE_STAGE=
CACHE_PID=0
release_cache() {
  (( CACHE_PID == sysparams[pid] )) || return 0
  [[ -z "$CACHE_STAGE" ]] || rm -rf -- "$CACHE_STAGE"
  rmdir -- "$CACHE_LOCK" 2>/dev/null || true
  CACHE_PID=0 CACHE_STAGE=
}
TRAPEXIT() { release_cache; release_lock; }
TRAPZERR() { release_cache; release_lock; }
TRAPHUP() { exit 129; }
TRAPINT() { exit 130; }
TRAPTERM() { exit 143; }

cache_publish() {
  local target=$1 start=$SECONDS
  shift
  [[ ! -d "$target" ]] || return 0
  mkdir -p "${target:h}"
  CACHE_LOCK="$target.lock"
  until mkdir "$CACHE_LOCK" 2>/dev/null; do
    (( SECONDS - start < 900 )) || die "timeout waiting for $CACHE_LOCK"
    sleep 1
  done
  CACHE_PID=$sysparams[pid]
  if [[ ! -d "$target" ]]; then
    CACHE_STAGE=$(mktemp -d "$target.tmp.XXXXXX")
    "$@" "$CACHE_STAGE"
    mv "$CACHE_STAGE/result" "$target"
  fi
  release_cache
}

prepare_mirror() {
  local url=$1 pin=$2 mirror="$3/result"
  git init -q --bare "$mirror"
  git -C "$mirror" config uploadpack.allowFilter true
  git -C "$mirror" fetch --quiet --depth=1 --no-tags "$url" "${pin}:refs/heads/pin"
}

checkout_pin() {
  local dst=$1 url=$2 pin=$3 mirror="$QLN_CACHE_DIR/mirrors/${2:t:r}-$3.git"
  local alternates="$dst/.git/objects/info/alternates"
  if [[ ! -e "$dst/.git" ]]; then
    [[ ! -d "$dst" || -z "$(ls -A "$dst")" ]] || die "nonempty source without Git metadata: $dst"
    cache_publish "$mirror" prepare_mirror "$url" "$pin"
    git clone -q --no-checkout --depth=1 --filter=blob:none --reference-if-able "$mirror" -b pin "file://$mirror" "$dst"
    grep -Fqx "$mirror/objects" "$alternates" 2>/dev/null || print -r -- "$mirror/objects" >> "$alternates"
  elif [[ -f "$alternates" ]] && grep -Fqx "$mirror/objects" "$alternates"; then
    cache_publish "$mirror" prepare_mirror "$url" "$pin"
  elif ! git -C "$dst" cat-file -e "$pin^{commit}" 2>/dev/null; then
    cache_publish "$mirror" prepare_mirror "$url" "$pin"
    git -C "$dst" fetch -q --depth=1 "$mirror" pin
  fi
  git -C "$dst" update-ref --no-deref HEAD "$pin"
  [[ "$dst" == "$QLN_SRC" ]] || git -C "$dst" read-tree --reset -u "$pin"
}

enable_ccache() {
  [[ "${QLN_CCACHE:-1}" != 0 && $+commands[ccache] == 1 ]] || return 0
  local base="${ROOT:A}"
  while [[ "${QLN_SRC:A}/" != "$base/"* || "${QLN_BUILD:A}/" != "$base/"* ]]; do
    [[ "$base" != / ]] || break
    base=${base:h}
  done
  export CCACHE_DIR="$QLN_CACHE_DIR/ccache" CCACHE_MAXSIZE=10G CCACHE_BASEDIR="$base" CCACHE_NOHASHDIR=true
  export CCACHE_SLOPPINESS=include_file_mtime,include_file_ctime,time_macros
  export CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_CXX_COMPILER_LAUNCHER=ccache CMAKE_OBJC_COMPILER_LAUNCHER=ccache
  make_cc=("CC=ccache ${CC:-cc}")
}

sync_overlay() {
  local dst="$QLN_SRC/code/renderermtl"
  mkdir -p "$dst"
  rsync -ac --delete --exclude '.qln-overlay-stamp' "$ROOT/renderermtl/" "$dst/" || die "rsync renderermtl/ into $dst failed"
  {
    print -r -- "source=$ROOT/renderermtl"
    print -r -- "commit=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown)"
    print -r -- "synced=$(date '+%F %T')"
  } >"$dst/.qln-overlay-stamp"
}

fetch_ioquakezero() {
  local src="$QLN_SRC" p
  no_game
  say "1/4 fetching ioquakezero at ${IOQL_COMMIT[1,8]}, patches/ioquakezero, and renderermtl overlay"
  mkdir -p "${src:h}"
  checkout_pin "$src" "$IOQL_URL" "$IOQL_COMMIT"
  local index tree sub expected url
  index=$(git -C "$src" rev-parse --absolute-git-dir)/qln-index
  GIT_INDEX_FILE="$index" git -C "$src" read-tree "$IOQL_COMMIT"
  for p in "$ROOT"/patches/ioquakezero/*.patch(N); do
    GIT_INDEX_FILE="$index" git -C "$src" apply --cached "$p" || die "${p:t} does not apply cleanly to ioquakezero $IOQL_COMMIT"
  done
  tree=$(GIT_INDEX_FILE="$index" git -C "$src" write-tree)
  git -C "$src" read-tree --reset -u "$tree"
  git -C "$src" clean --quiet -fd -e code/SDL3 -e code/libogg -e code/libvorbis -e code/renderermtl
  for sub expected in code/SDL3 "$IOQL_SDL3_COMMIT" code/libogg "$IOQL_OGG_COMMIT" code/libvorbis "$IOQL_VORBIS_COMMIT"; do
    [[ "$(git -C "$src" rev-parse "$IOQL_COMMIT:$sub")" == "$expected" ]] || die "unexpected pin for $sub"
    url=$(git config -f "$src/.gitmodules" "submodule.$sub.url")
    checkout_pin "$src/$sub" "$url" "$expected"
  done
  grep -q '^#define QZ_BUILD_KEY ""$' "$src/code/qcommon/official_key.h" || die "code/qcommon/official_key.h does not define empty QZ_BUILD_KEY"
  local rvk_changed
  rvk_changed=$(git -C "$src" diff --name-only HEAD -- code/renderervk/)
  [[ "$rvk_changed" == "code/renderervk/tr_local.h" ]] || die "unexpected diff in code/renderervk/: $rvk_changed"

  sync_overlay
}

sdl_path() {
  local hash
  hash=$({
    print -rl -- "$IOQL_SDL3_COMMIT" "$QLN_PLATFORM" "$QLN_ARCH" "${MACOSX_DEPLOYMENT_TARGET:-}" "${SDKROOT:-}" \
      "${CC:-cc}" "${CFLAGS:-}" "${LDFLAGS:-}" "$functions[compile_sdl3]"
    ${=CC:-cc} --version
    cmake --version
  } | shasum -a 256 | cut -d' ' -f1)
  QLN_SDL="$QLN_CACHE_DIR/deps/$hash"
}

compile_sdl3() {
  local src="$QLN_SRC/code/SDL3" stage=$1
  no_game
  say "2/4 SDL3 at ${IOQL_SDL3_COMMIT[1,8]} (shared, -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON)"
  local map="-ffile-prefix-map=${QLN_SRC:h}/="
  local -a extra=()
  if [[ "$UNAME_S" == Darwin ]]; then
    extra+=(-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" -DCMAKE_INSTALL_NAME_DIR=@rpath -DCMAKE_OBJC_FLAGS="$map")
  else
    extra+=(-DSDL_UNIX_CONSOLE_BUILD=ON -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF)
  fi
  local -a gen=()
  whence -p ninja >/dev/null && gen=(-G Ninja)
  {
    ${QLN_NICE[@]} cmake -S "$src" -B "$stage/build" "${gen[@]}" \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_FLAGS="$map" \
      -DCMAKE_INSTALL_PREFIX="$QLN_SDL" \
      -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_RPATH=OFF \
      -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON \
      -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
      "${extra[@]}" &&
    ${QLN_NICE[@]} cmake --build "$stage/build" -j "$QLN_JOBS" &&
    DESTDIR="$stage/root" ${QLN_NICE[@]} cmake --install "$stage/build"
  } >"$LOGS/ql-native-build-sdl3.log" 2>&1 || { tail -30 "$LOGS/ql-native-build-sdl3.log" >&2; die "SDL3 does not build: $LOGS/ql-native-build-sdl3.log"; }
  mv "$stage/root$QLN_SDL" "$stage/result"
  [[ -e "$stage/result/lib/libSDL3.$QLN_SHLIBEXT" ]] || die "SDL3 built no shared library"
}

build_ioquakezero() {
  local src="$QLN_SRC" b="$QLN_BUILD/ioquakezero"
  no_game
  say "3/4 ioquakezero at ${IOQL_COMMIT[1,8]} (USE_METAL=1, shared renderervk frontend + renderermtl)"
  local map="-ffile-prefix-map=${QLN_SRC:h}/= -ffile-prefix-map=$ROOT/="
  if [[ "$UNAME_S" == Darwin ]]; then
    make_cc+=("MACOSX_VERSION_MIN=$MACOSX_DEPLOYMENT_TARGET")
    prepare_macos_make_dir "$b/release-$QLN_PLATFORM-$QLN_ARCH"
  fi
  {
    export PKG_CONFIG_LIBDIR="$QLN_SDL/lib/pkgconfig"
    unset PKG_CONFIG_PATH
    ${QLN_NICE[@]} make -C "$src" -j"$QLN_JOBS" \
      "${make_cc[@]}" BUILD_DIR="$b" \
      PLATFORM="$QLN_PLATFORM" \
      ARCH="$QLN_ARCH" \
      USE_METAL=1 \
      CLIENTBIN=ioquakelive BASEGAME=baseq3 \
      BUILD_CLIENT=1 \
      BUILD_GAME_SO=1 \
      BUILD_BASEGAME=1 \
      BUILD_RENDERER_METAL=1 \
      BUILD_RENDERER_OPENGL1=0 \
      BUILD_RENDERER_OPENGL2=0 \
      BUILD_RENDERER_VULKAN=0 \
      USE_CURL=0 \
      USE_MUMBLE=0 \
      CFLAGS="$map" \
      release
  } >"$LOGS/ql-native-build-ioql.log" 2>&1 || { tail -40 "$LOGS/ql-native-build-ioql.log" >&2; die "ioquakezero does not build: $LOGS/ql-native-build-ioql.log"; }
}

bundle_defaults() {
  case "${QLN_BUNDLE:-checkout}" in
    checkout)
      BUNDLE_ROOT="$WORK" BUNDLE_DOWNLOADS="$DOWNLOADS" BUNDLE_LOGS="$LOGS" BUNDLE_UPDATES="$WORK/updates"
      BUNDLE_WORK="$QLN_WORK" BUNDLE_STORE="$QLN_STORE" BUNDLE_HOME="$QLN_HOME"
      BUNDLE_DATA=(
        "$QLN_DEPOT_COPY"
        "$QLN_STEAM_COPY"
        "$QL_DIR"
        '${HOME}/Library/Application Support/Quakes on Mac/bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live'
        '${HOME}/Library/Application Support/QL on Mac/bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live'
        "$QLN_IMPORTED"
      ) ;;
    shared)
      local dirs
      dirs=("${(@f)$(env -u QOM_ROOT -u QL_WORK -u QL_LOGS -u QL_DOWNLOADS QOM_SHARED=1 HOME='${HOME}' zsh -fc 'source "$1"; print -rl -- "$WORK" "$DOWNLOADS" "$LOGS" "$GAMES_DIR/quakelive"' platform "$([[ -f "${${(%):-%x}:A:h}/platform.zsh" ]] && print -r -- "${${(%):-%x}:A:h}/platform.zsh" || print -r -- "$SHARED/scripts/platform.zsh")")}")
      [[ $#dirs == 4 && -z "${(M)dirs:#^\$\{HOME\}/*}" ]] || die "scripts/platform.zsh did not say where the shared folders are"
      BUNDLE_ROOT="$dirs[1]" BUNDLE_DOWNLOADS="$dirs[2]" BUNDLE_LOGS="$dirs[3]"
      BUNDLE_UPDATES="${dirs[2]:h}/updates"
      BUNDLE_WORK="$dirs[4]" BUNDLE_STORE='${QLN_WORK}/data' BUNDLE_HOME='${QLN_WORK}/home'
      BUNDLE_DATA=() ;;
    *) die "QLN_BUNDLE is checkout, shared, pack or app" ;;
  esac
}

unpack_sparkle() {
  local dir
  dir=$(sparkle_dir "$1/result")
}

shared_sparkle() {
  source "$SHARED/scripts/sparkle.zsh"
  local cache="$QLN_CACHE_DIR/downloads/$SPARKLE_SHA256"
  cache_publish "$cache" unpack_sparkle
  export FIRSTSTART_SPARKLE="$cache/sparkle-$SPARKLE_VERSION"
}

build_firststart() {
  local b="$ROOT/app/build.zsh"
  [[ "$UNAME_S" == Darwin && -z "${QLN_FIRSTSTART:-}" && -f "$b" ]] || return 0
  grep -q 'gameID = "quakelive"' "$ROOT/app/QLNativeOnboardingModel.swift" 2>/dev/null || return 0
  no_game
  say "the first-start window (app)"
  [[ -n "${FIRSTSTART_SPARKLE:-}" ]] || shared_sparkle
  zsh "$b" >"$LOGS/ql-native-build-firststart.log" 2>&1 ||
    { tail -20 "$LOGS/ql-native-build-firststart.log" >&2; die "the first-start window does not build: $LOGS/ql-native-build-firststart.log (QLN_FIRSTSTART=0 builds the bundle without it)"; }
}

firststart_dir() {
  local d
  if (( ${+QLN_FIRSTSTART} )); then
    d="$QLN_FIRSTSTART"
  else
    grep -q 'gameID = "quakelive"' "$ROOT/app/QLNativeOnboardingModel.swift" 2>/dev/null || return 1
    d="$ROOT/app/.build"
  fi
  [[ -n "$d" && "$d" != 0 && -x "$d/FirstStart" ]] && print -r -- "$d"
}

put_firststart() {
  local app="${1:-$QLN_APP}" from f here="${${(%):-%x}:A:h}"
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
  for f in ql-background.jpg ql-logo.png; do
    [[ ! -f "$from/Resources/Art/$f" ]] || cp -f "$from/Resources/Art/$f" "$res/Art/$f"
  done
  cp -p "$here/ql-native.zsh" "$res/scripts/ql-native.zsh" || die "scripts/ql-native.zsh does not copy into the bundle"
  local csrc="$here/common.zsh"; [[ -f "$csrc" ]] || csrc="$SHARED/scripts/common.zsh"
  cp -p "$csrc" "$res/scripts/common.zsh" || die "scripts/common.zsh does not copy into the bundle"
  print -rl -- "game=quakelive" "script=scripts/ql-native.zsh" >"$res/first-start.conf"
}

check_sign_prereqs() {
  if [[ "$QLN_SIGN_IDENTITY" != "-" && ! -f "$QLN_ENTITLEMENTS" ]]; then
    die "Developer ID signing requires entitlements file (QLN_ENTITLEMENTS=$QLN_ENTITLEMENTS)"
  fi
}

sign_item() {
  local target=$1
  local -a args=(--force --sign "$QLN_SIGN_IDENTITY")
  if [[ "$QLN_SIGN_IDENTITY" != "-" ]]; then
    check_sign_prereqs
    args+=(--options runtime --timestamp --entitlements "$QLN_ENTITLEMENTS")
  fi
  codesign "${args[@]}" "$target"
}

sign_qzbin_pk3() {
  [[ "$QLN_SIGN_IDENTITY" != "-" ]] || return 0
  setopt localtraps
  local pk3=${1:A} tmp staged d
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/qln-qzbin.XXXXXX") || return 1
  staged=$(mktemp -d "${pk3:h}/.qzbin-stage.XXXXXX") || { rm -rf -- "$tmp"; return 1; }
  trap "rm -rf -- ${(q)tmp} ${(q)staged}" EXIT
  trap "rm -rf -- ${(q)tmp} ${(q)staged}; exit 130" INT
  trap "rm -rf -- ${(q)tmp} ${(q)staged}; exit 143" TERM

  unzip -q "$pk3" -d "$tmp" || return 1
  find "$tmp" \( -name '__MACOSX' -o -name '.DS_Store' \) -prune -exec rm -rf -- {} + || return 1
  local -a dylibs=("$tmp"/**/*.dylib(N.))
  (( $#dylibs > 0 )) || return 1
  for d in "${dylibs[@]}"; do
    [[ -w "$d" ]] || chmod u+w "$d" || return 1
    strip -S "$d" >/dev/null 2>&1 || true
    codesign --force --timestamp --options runtime --sign "$QLN_SIGN_IDENTITY" "$d" || return 1
  done
  ( cd "$tmp" && zip -q -X -r "$staged/qzbin.pk3" . ) || return 1
  chmod 0644 "$staged/qzbin.pk3" || return 1
  mv -f "$staged/qzbin.pk3" "$pk3"
}

SPARKLE_LICENSE=
put_sparkle() {
  local fw="$QLN_APP/Contents/Frameworks/Sparkle.framework" dir from="" f
  rm -rf "$QLN_APP/Contents/Frameworks"
  [[ -n "$(otool -L "$QLN_BIN/FirstStart" 2>/dev/null | grep 'Sparkle.framework' || true)" || -n "${QLN_FEED_URL:-}" ]] || return 0
  if [[ -n "${QLN_SPARKLE:-}" ]]; then
    from="$QLN_SPARKLE/Sparkle.framework" SPARKLE_LICENSE="$QLN_SPARKLE/LICENSE"
  elif dir=$(firststart_dir) && [[ -d "$dir/Frameworks/Sparkle.framework" ]]; then
    from="$dir/Frameworks/Sparkle.framework"
    if [[ -n "${FIRSTSTART_SPARKLE:-}" ]]; then
      SPARKLE_LICENSE="$FIRSTSTART_SPARKLE/LICENSE"
    else
      source "$SHARED/scripts/sparkle.zsh"
      SPARKLE_LICENSE="$QLN_CACHE_DIR/downloads/$SPARKLE_SHA256/sparkle-$SPARKLE_VERSION/LICENSE"
      [[ -f "$SPARKLE_LICENSE" ]] || SPARKLE_LICENSE="$SHARED/.cache/sparkle-$SPARKLE_VERSION/LICENSE"
    fi
  elif [[ -f "$SHARED/scripts/sparkle.zsh" ]]; then
    shared_sparkle
    dir=$FIRSTSTART_SPARKLE
    from="$dir/Sparkle.framework" SPARKLE_LICENSE="$dir/LICENSE"
  fi
  [[ -d "$from" ]] || die "Sparkle.framework not found (QLN_SPARKLE, FirstStart build, or scripts/release/sparkle.zsh)"
  mkdir -p "$QLN_APP/Contents/Frameworks"
  ditto "$from" "$fw" || die "Sparkle.framework does not copy"
  rm -rf "$fw/XPCServices" "$fw/Versions/B/XPCServices"
  if [[ -f "$QLN_BIN/FirstStart" ]]; then
    [[ -n "$(otool -l "$QLN_BIN/FirstStart" | grep '@executable_path/../Frameworks' || true)" ]] ||
      install_name_tool -add_rpath @executable_path/../Frameworks "$QLN_BIN/FirstStart" || die "FirstStart takes no @executable_path/../Frameworks rpath"
  fi
  check_sign_prereqs
  for f in "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" "$fw"; do
    sign_item "$f" >/dev/null 2>&1 || die "$f does not sign"
  done
}

put_licenses() {
  local to="$QLN_APP_RES/Licenses" f
  rm -rf "$to"; mkdir -p "$to"
  [[ ! -f "$QLN_SRC/COPYING.txt" ]] || cp "$QLN_SRC/COPYING.txt" "$to/ioquakezero-GPL-2.0.txt"
  [[ ! -f "$QLN_SRC/code/SDL3/LICENSE.txt" ]] || cp "$QLN_SRC/code/SDL3/LICENSE.txt" "$to/SDL3-zlib.txt"
  [[ ! -f "$SHARED/applauncher/LICENSE" ]] || cp "$SHARED/applauncher/LICENSE" "$to/applauncher-LGPL-2.1.txt"
  [[ ! -f "$SHARED/kit/LICENSE" ]] || cp "$SHARED/kit/LICENSE" "$to/launcher-kit-MIT.txt"
  [[ -z "${SPARKLE_LICENSE:-}" || ! -f "$SPARKLE_LICENSE" ]] || cp "$SPARKLE_LICENSE" "$to/Sparkle-LICENSE.txt"
  for f in "$SHARED"/kit/Resources/Fonts/*OFL*.txt(N[1]); do
    [[ ! -d "$QLN_APP_RES/Fonts" ]] || cp "$f" "$to/BarlowCondensed-OFL.txt"
  done
  {
    print -r -- "What is in this app, and under which licence"
    print -r -- ""
    print -r -- "Contents/MacOS/$QLN_EXE, Contents/MacOS/$QLN_REF, Contents/Resources/renderermtl.metallib, Contents/Resources/baseq3/qzbin.pk3, pak01.pk3"
    print -r -- "  ioquakezero ($IOQL_URL) at commit $IOQL_COMMIT, with patches/ioquakezero and renderermtl (native Metal backend)."
    print -r -- "  GNU General Public License, version 2 or later: ioquakezero-GPL-2.0.txt."
    print -r -- "Contents/MacOS/libSDL3*.dylib"
    print -r -- "  SDL3 at commit $IOQL_SDL3_COMMIT (built with -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON): SDL3-zlib.txt."
    [[ ! -f "$to/applauncher-LGPL-2.1.txt" ]] || print -r -- "Contents/MacOS/launch: applauncher (GNU Lesser General Public License, version 2.1 or later: applauncher-LGPL-2.1.txt)."
    [[ ! -f "$to/launcher-kit-MIT.txt" ]] || print -r -- "Contents/MacOS/FirstStart: shared SwiftUI launcher kit (MIT License: launcher-kit-MIT.txt)."
    [[ ! -f "$to/BarlowCondensed-OFL.txt" ]] || print -r -- "Contents/Resources/Fonts: Barlow Condensed (BarlowCondensed-OFL.txt)."
    [[ ! -d "$QLN_APP/Contents/Frameworks/Sparkle.framework" ]] || print -r -- "Contents/Frameworks/Sparkle.framework: Sparkle (Sparkle-LICENSE.txt)."
  } >"$to/README.txt"
}

put_icon() {
  [[ "$UNAME_S" == Darwin ]] || return 0
  local doc="$ROOT/release/AppIcon.icon" out="$QLN_BUILD/icon"
  if (( ! QLN_RELEASE )); then
    rm -f "$QLN_APP/Contents/Resources/"{Assets.car,AppIcon.icns}
  fi
  if [[ ! -f "$doc/icon.json" ]]; then
    (( QLN_RELEASE )) && die "the app has no icon document ($doc)"
    say "warning: no icon document at $doc; skipping icon compilation"
    return 0
  fi
  if ! xcrun -f actool >/dev/null 2>&1; then
    (( QLN_RELEASE )) && die "the app requires xcrun actool to compile $doc"
    say "warning: xcrun actool is unavailable; skipping icon compilation"
    return 0
  fi
  mkdir -p "$LOGS"
  rm -rf "$out"; mkdir -p "$out"
  if ! xcrun actool "$doc" --compile "$out" --platform macosx --minimum-deployment-target 15.0 \
    --app-icon AppIcon --output-partial-info-plist "$out/partial.plist" >"$LOGS/ql-native-build-icon.log" 2>&1 || \
    [[ ! -f "$out/Assets.car" || ! -f "$out/AppIcon.icns" ]]; then
    cat "$LOGS/ql-native-build-icon.log" >&2
    (( QLN_RELEASE )) && die "the app has no icon ($doc did not compile)"
    say "warning: $doc did not compile; continuing without icon"
    return 0
  fi
  mkdir -p "$QLN_APP/Contents/Resources"
  cp -f "$out/Assets.car" "$out/AppIcon.icns" "$QLN_APP/Contents/Resources/"
}

write_bundle() {
  local window=0
  bundle_defaults
  mkdir -p "$QLN_APP/Contents/MacOS" "$QLN_APP/Contents/Resources"
  ! put_firststart "$QLN_APP" || window=1
  local minimum="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
  if (( window )) && [[ "$minimum" == <->.<-> ]] && (( minimum < 15.0 )); then minimum=15.0; fi
  local short="${QLN_APP_VERSION}-dev" number=${IOQL_COMMIT[1,8]} more=""
  if (( QLN_RELEASE )); then
    short=$QLN_APP_VERSION number=$QLN_APP_VERSION
    more+="  <key>CFBundleDevelopmentRegion</key><string>en</string>"$'\n'
    more+="  <key>LSArchitecturePriority</key><array><string>arm64</string></array>"$'\n'
    more+="  <key>NSHumanReadableCopyright</key><string>Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake Live is a trademark of id Software LLC. Built from ioquakezero (GPL-2.0) and renderermtl.</string>"$'\n'
  fi
  if (( QLN_RELEASE )) || [[ -f "$ROOT/release/AppIcon.icon/icon.json" ]]; then
    more+="  <key>CFBundleIconFile</key><string>AppIcon</string>"$'\n'"  <key>CFBundleIconName</key><string>AppIcon</string>"$'\n'
  fi
  if [[ -n "${QLN_FEED_URL:-}" ]]; then
    (( window )) || die "QLN_FEED_URL needs a first-start window (QLN_FIRSTSTART) to check and offer updates"
    [[ "${QLN_ED_PUBLIC_KEY:-}" == [A-Za-z0-9+/=]## ]] || die "QLN_FEED_URL needs QLN_ED_PUBLIC_KEY (Sparkle's public key)"
    [[ "$QLN_FEED_URL" == https://[A-Za-z0-9._~/-]## ]] || die "QLN_FEED_URL is not an https address: $QLN_FEED_URL"
    more+="  <key>SUFeedURL</key><string>$QLN_FEED_URL</string>"$'\n'"  <key>SUPublicEDKey</key><string>$QLN_ED_PUBLIC_KEY</string>"$'\n'
    more+="  <key>SUEnableAutomaticChecks</key><false/>"$'\n'"  <key>SUVerifyUpdateBeforeExtraction</key><true/>"$'\n'
    more+="  <key>SUAllowsAutomaticUpdates</key><false/>"$'\n'"  <key>SUAutomaticallyUpdate</key><false/>"$'\n'
  fi
  cat >"$QLN_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$QLN_BUNDLE_NAME</string>
  <key>CFBundleDisplayName</key><string>$QLN_BUNDLE_NAME</string>
  <key>CFBundleIdentifier</key><string>$QLN_BUNDLE_ID</string>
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
    plutil -lint -s "$QLN_APP/Contents/Info.plist" || die "$QLN_APP/Contents/Info.plist is not a valid property list"
  fi
  printf 'APPL????' >"$QLN_APP/Contents/PkgInfo"
  cc -O2 ${=LAUNCHER_ARCH} -Wall -Wextra -ffile-prefix-map="$ROOT/"= -ffile-prefix-map="$SHARED/"= -o "$QLN_APP/Contents/MacOS/launch" "$SHARED/applauncher/applauncher.c" || die "the bundle's launcher does not compile"
  {
    print -r -- "# written by scripts/ql-native.zsh build"
    print -r -- "run $QLN_EXE"
    print -r -- "env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
    print -r -- "env QLM_PRESENT=async"
    print -r -- "env QLM_ONE_ON_ITS_WAY=1"
    print -r -- "env QOM_LOGS=$BUNDLE_LOGS"
    print -r -- "env QL_WORK=$BUNDLE_ROOT"
    print -r -- "env QL_DOWNLOADS=$BUNDLE_DOWNLOADS"
    print -r -- "env QLN_WORK=$BUNDLE_WORK"
    print -r -- "env QLN_STORE=$BUNDLE_STORE"
    print -r -- "env QLN_HOME=$BUNDLE_HOME"
    print -r -- 'env QLN_APP=${APPLAUNCHER_FOLDER}/../..'
    print -r -- 'log ${QOM_LOGS}/ql-native.log'
    if (( window )); then
      print -r -- "window FirstStart"
      print -r -- "env APPLAUNCHER_WINDOW=1"
    fi
    if (( window )) && [[ -n "${QLN_FEED_URL:-}" ]] && grep -q '"window-if"' "$SHARED/applauncher/applauncher.c"; then
      print -r -- "env QOM_UPDATE_AVAILABLE=$BUNDLE_UPDATES/quakelive-native.available"
      print -r -- 'window-if ${QOM_UPDATE_AVAILABLE}'
      print -r -- "daily $BUNDLE_UPDATES/quakelive-native.checked|FirstStart --check-updates"
      print -r -- "before \${APPLAUNCHER_FOLDER}/../Resources/scripts/ql-native.zsh|daily-check|$BUNDLE_UPDATES/quakelive-native.checked|\${APPLAUNCHER_FOLDER}/FirstStart"
    fi
    print -rl -- "arg +set" "arg fs_basepath" "arg-folder-with baseq3/pak00.pk3|\${QLN_DATA:-}|\${QLN_STORE}/current${BUNDLE_DATA:+|}${(j:|:)BUNDLE_DATA}"
    print -rl -- "arg +set" "arg fs_homepath" 'arg ${QLN_HOME}'
    print -rl -- "arg +set" "arg cl_renderer" "arg metal"
    print -r -- "args-env QLN_LAUNCH_ARGS"
    print -rl -- "arg +set" "arg r_swapInterval" "arg 0"
    print -rl -- "arg +set" "arg r_fullscreen" "arg 2"
    print -rl -- "arg +set" "arg r_mode" "arg -2"
    print -rl -- "arg +set" "arg logfile" "arg 2"
  } >"$QLN_APP/Contents/Resources/launcher.conf"
}

audit_depfiles() {
  local depdir="$QLN_BUILD/ioquakezero/release-$QLN_PLATFORM-$QLN_ARCH/renderermtl"
  local -a deps=("$depdir"/*.d(N))
  (( $#deps > 0 )) || die "no -MD dependency files found in $depdir"
  if grep -rnE 'renderercommon/vulkan|renderervk/vk\.h|SDL_vulkan\.h|glmt/' "$depdir"/*.d >&2; then
    die "-MD dependency files reference a forbidden Vulkan or glmt header (above)"
  fi
  say "depfile audit passed: $#deps .d files, zero Vulkan/glmt headers"
}

purge_stale_glmt_bins() {
  rm -f "$QLN_BIN"/libglmt*(N) "$QLN_BIN"/opengl1*(N)
}

audit_no_glmt_bins() {
  local -a stale=("$QLN_BIN"/libglmt*(N) "$QLN_BIN"/opengl1*(N))
  (( $#stale == 0 )) || die "stale glmt/opengl1 binaries remain in $QLN_BIN: $stale"
}

bundle_stamp() {
  local -a inputs=(
    "$SHARED"/kit/Sources/*.swift(N) "$SHARED"/kit/Resources/Fonts/*(N.)
    "$SHARED"/kit/launcher-sources.list(N.) "$SHARED"/kit/LICENSE(N.)
    "$ROOT"/app/{*.swift,tools/*.swift,build.zsh}(N)
    "$ROOT"/app/Resources/Art/ql-background.jpg(N.)
    "$ROOT"/app/Resources/Art/ql-logo.png(N.)
    "$ROOT"/release/AppIcon.icon/**/*(N.)
    "$SHARED"/applauncher/applauncher{.c,_handover.h} "$SHARED"/applauncher/LICENSE(N.)
    "$ROOT"/scripts/ql-native.zsh
    "$SHARED"/scripts/{common,platform,sparkle}.zsh
    "$QLN_SDL"/lib/libSDL3*.dylib(N.) "$QLN_APP_RES/launcher.conf"
    "$QLN_APP/Contents/_CodeSignature/CodeResources"
  )
  [[ "$QLN_SIGN_IDENTITY" == - ]] || inputs+=("$QLN_ENTITLEMENTS")
  [[ -z "${QLN_FIRSTSTART:-}" ]] || inputs+=("$QLN_FIRSTSTART"/**/*(N.))
  {
    print -rl -- "$QLN_APP" "$QLN_BUNDLE" "$QLN_RELEASE" "$QLN_BUNDLE_NAME" "$QLN_BUNDLE_ID" "$QLN_APP_VERSION" \
      "$MACOSX_DEPLOYMENT_TARGET" "$QLN_SIGN_IDENTITY" "${QLN_FIRSTSTART:-}" "${QLN_FEED_URL:-}" "${QLN_ED_PUBLIC_KEY:-}"
    shasum -a 256 "$inputs[@]"
  } | shasum -a 256 | cut -d' ' -f1
}

check_shared_bundle() {
  local issues
  issues=$(source "$ROOT/scripts/release/quakelive-native.zsh" && release_check "$QLN_APP")
  [[ -z "$issues" ]] || die "$issues"
}

install_ioquakezero() {
  local request=${1:-install} fast=0 stamp="$QLN_BUILD/shared.stamp" hashes="" can_stamp=0
  local out="$QLN_BUILD/ioquakezero/release-$QLN_PLATFORM-$QLN_ARCH" f r
  say "4/4 staging into $QLN_BIN and auditing linkage/symbols/-MD depfiles"
  ioql_running && die "ioquakelive runs from $QLN_BIN: scripts/ql-native.zsh stop first"
  [[ -x "$out/$QLN_EXE" && -f "$out/$QLN_REF" && -f "$out/baseq3/qzbin.pk3" && -f "$out/baseq3/pak01.pk3" ]] ||
    die "missing build outputs in $out: $LOGS/ql-native-build-ioql.log"

  audit_depfiles

  local -a files=("$QLN_EXE" "$QLN_REF" baseq3/qzbin.pk3 baseq3/pak01.pk3) changed
  if [[ "$UNAME_S" == Darwin ]]; then
    check_sign_prereqs
    [[ -f "$out/renderermtl.metallib" ]] || die "missing prebuilt $out/renderermtl.metallib: $LOGS/ql-native-build-ioql.log"
    files+=(renderermtl.metallib)
    if [[ "${QLN_BUNDLE:-checkout}" == shared && "$QLN_RELEASE" == 0 &&
          "${QLN_FIRSTSTART:-}" != 0 && -z "${QLN_SPARKLE:-}${FIRSTSTART_SPARKLE:-}" && "$request" != install ]]; then
      can_stamp=1
      hashes=$(cd "$out" && shasum -a 256 "$files[@]")
      if [[ "$request" == --fast && -s "$stamp" && -f "$QLN_APP_RES/launcher.conf" &&
            -s "$QLN_APP/Contents/_CodeSignature/CodeResources" &&
            "$(head -1 "$stamp")" == "$(bundle_stamp)" ]] && codesign --verify --deep --strict "$QLN_APP" 2>/dev/null; then
        local line
        for line in "${(@f)hashes}"; do
          grep -Fqx -- "$line" "$stamp" || changed+=("${line#*  }")
        done
        fast=1
        source "$SHARED/scripts/sparkle.zsh"
        say "fast shared restage"
      fi
    fi
    rm -f "$stamp"
    if (( ! fast )); then
      [[ "$request" == install ]] || build_firststart
      write_bundle
    fi
  fi

  mkdir -p "$QLN_BIN" "$QLN_APP_RES/baseq3"
  purge_stale_glmt_bins
  rm -f "$QLN_APP_RES/baseq3/iobin.pk3"
  local dst
  (( fast )) || changed=("$files[@]")
  for f in $changed; do
    dst=$QLN_APP_RES
    [[ "$f" != "$QLN_EXE" && "$f" != "$QLN_REF" ]] || dst=$QLN_BIN
    cp -f "$out/$f" "$dst/$f.new"
    mv -f "$dst/$f.new" "$dst/$f"
  done

  if [[ "$UNAME_S" == Darwin ]]; then
    if (( ${changed[(Ie)baseq3/qzbin.pk3]} )); then
      sign_qzbin_pk3 "$QLN_APP_RES/baseq3/qzbin.pk3" || die "failed to sign gamecode dylibs inside qzbin.pk3"
    fi
    [[ "$(LC_ALL=C head -c 4 "$QLN_APP_RES/renderermtl.metallib")" == "MTLB" ]] ||
      die "$QLN_APP_RES/renderermtl.metallib does not have MTLB header"
    (( fast )) || cp -a "$QLN_SDL/lib"/libSDL3*.dylib "$QLN_BIN/"
    local -a sdl_real=("$QLN_BIN"/libSDL3*.dylib(N.))
    (( $#sdl_real >= 1 )) || die "SDL3 installed no libSDL3 dylib in $QLN_SDL/lib"
    (( ! ${changed[(Ie)$QLN_REF]} )) || install_name_tool -id "@rpath/$QLN_REF" "$QLN_BIN/$QLN_REF" >/dev/null 2>&1 || die "$QLN_REF takes no @rpath install name"
    local -a mine=($sdl_real "$QLN_BIN/$QLN_REF" "$QLN_BIN/$QLN_EXE")
    for f in $mine; do
      if (( fast && ! ${changed[(Ie)${f:t}]} )); then continue; fi
      for r in ${(f)"$(otool -l "$f" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')"}; do
        install_name_tool -delete_rpath "$r" "$f" >/dev/null 2>&1 || die "$f keeps rpath $r"
      done
      if [[ "$f" == "$QLN_BIN/$QLN_EXE" || "$f" == "$QLN_BIN/$QLN_REF" ]]; then
        install_name_tool -add_rpath @loader_path "$f" >/dev/null 2>&1 || die "$f takes no @loader_path rpath"
      fi
      strip -S "$f" >/dev/null 2>&1 || die "$f does not strip"
      sign_item "$f" >/dev/null 2>&1 || die "$f does not sign"
    done
    if (( ! fast )); then
      strip -x "$QLN_BIN/launch" >/dev/null 2>&1 || die "launch does not strip"
      sign_item "$QLN_BIN/launch" >/dev/null 2>&1 || die "launch does not sign"
      if [[ -f "$QLN_BIN/FirstStart" ]]; then
        strip -x "$QLN_BIN/FirstStart" >/dev/null 2>&1 || die "$QLN_BIN/FirstStart does not strip"
        put_sparkle
        sign_item "$QLN_BIN/FirstStart" >/dev/null 2>&1 || die "$QLN_BIN/FirstStart does not sign"
      else
        say "no first-start window in this bundle (QLN_FIRSTSTART names a built FirstStart folder)"
      fi
    fi
    [[ ! -f "$QLN_BIN/FirstStart" ]] || mine+=("$QLN_BIN/FirstStart")
    audit_no_glmt_bins
    for f in "$QLN_BIN/$QLN_EXE" "$QLN_BIN/$QLN_REF" $sdl_real "$QLN_BIN/launch"; do
      [[ "$(lipo -archs "$f")" == "arm64" ]] || die "${f:t} arch is not arm64: $(lipo -archs "$f")"
      if otool -L "$f" | grep -E 'OpenGL(ES)?\.framework|/libGL[^a-z]|/libEGL|/libGLES|MoltenVK|libvulkan|libglmt' >&2; then
        die "${f:t} links a forbidden OpenGL/Vulkan/glmt library (above)"
      fi
      if otool -L "$f" | tail -n +2 | grep -v -E '^[[:space:]]+(/usr/lib/|/System/Library/|@rpath/(libSDL3[^[:space:]]*|metal[^[:space:]]*)\.dylib)' >&2; then
        die "${f:t} links a library that is not macOS's own or bundled SDL3/metal (above)"
      fi
    done
    if [[ -f "$QLN_BIN/FirstStart" ]]; then
      [[ "$(lipo -archs "$QLN_BIN/FirstStart")" == "arm64" ]] || die "FirstStart arch is not arm64: $(lipo -archs "$QLN_BIN/FirstStart")"
      if otool -L "$QLN_BIN/FirstStart" | grep -E 'OpenGL(ES)?\.framework|/libGL[^a-z]|/libEGL|/libGLES|MoltenVK|libvulkan|libglmt' >&2; then
        die "FirstStart links a forbidden OpenGL/Vulkan/glmt library (above)"
      fi
    fi
    for f in "$QLN_BIN/$QLN_EXE" "$QLN_BIN/$QLN_REF"; do
      if nm -u "$f" | grep -E '(^| )_?(SDL_GL_[A-Za-z0-9_]*|SDL_Vulkan_[A-Za-z0-9_]*|glX[A-Za-z0-9_]*|vk[A-Za-z0-9_]*|VK[A-Za-z0-9_]*|gl[A-Z][A-Za-z0-9_]*|glmt_[A-Za-z0-9_]*)(@|$| )' >&2; then
        die "${f:t} references forbidden OpenGL/Vulkan/glmt/SDL_GL/SDL_Vulkan symbols (above)"
      fi
    done
    if nm -m "$QLN_BIN/$QLN_REF" | grep -E ' _vk([A-Za-z0-9_]*|\b)| _VK([A-Za-z0-9_]*|\b)| _Vk([A-Za-z0-9_]*|\b)| _glmt_' >&2; then
      die "$QLN_REF contains forbidden _vk/_VK/_Vk/_glmt symbols in nm -m (above)"
    fi
    for f in "$QLN_BIN/$QLN_EXE" "$QLN_BIN/$QLN_REF"; do
      [[ "$(otool -l "$f" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')" == "@loader_path" ]] ||
        die "${f:t} LC_RPATH is not @loader_path"
    done
    if [[ "${QLN_BUNDLE:-checkout}" == shared ]]; then
      if LC_ALL=C grep -a -F -e "$HOME/" -e "$QLN_WORK/" -e "$ROOT/" \
           "$QLN_APP/Contents/Info.plist" "$QLN_APP_RES/launcher.conf" "$QLN_APP_RES/first-start.conf"(N) >/dev/null 2>&1; then
        die "shared bundle config still names a folder of this Mac"
      fi
    fi
    local left
    left=$(cat $mine "$QLN_BIN/launch" | { LC_ALL=C grep -a -o -F -e "$HOME/" -e "$QLN_WORK/" -e "$ROOT/" || true; } | wc -l | tr -d ' ')
    if (( left == 0 )); then
      say "the bundle's programs name no folder of this Mac"
    elif [[ "${QLN_BUNDLE:-checkout}" == shared ]]; then
      die "shared bundle binaries leak a build-host path $left times"
    else
      say "WARNING: the bundle's programs name a local path $left times"
    fi
    local commit
    commit=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || print none)
    [[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ]] || commit="$commit with changes"
    {
      print -r -- "ioquakezero ${IOQL_COMMIT[1,8]}, SDL3 ${IOQL_SDL3_COMMIT[1,8]}, renderermtl $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown), built $(date '+%F %T') (darwin-arm64)"
      print -r -- "commit $commit"
      (( ! QLN_RELEASE )) || print -r -- "app $QLN_APP_VERSION"
      [[ ! -d "$QLN_APP/Contents/Frameworks/Sparkle.framework" ]] || print -r -- "sparkle ${SPARKLE_VERSION:-bundled}"
    } >"$QLN_APP_RES/VERSION"
    if (( ! fast )); then
      put_licenses
      put_icon
    fi
    if (( QLN_RELEASE )); then
      [[ -f "$QLN_BIN/FirstStart" ]] || die "the standalone app needs the first-start window (QLN_FIRSTSTART, or quakelive support in app)"
      [[ -f "$QLN_APP/Contents/Resources/Assets.car" && -f "$QLN_APP/Contents/Resources/AppIcon.icns" ]] || die "the standalone app has no icon ($ROOT/release/AppIcon.icon did not compile)"
      [[ -z "${QLN_FEED_URL:-}" || -d "$QLN_APP/Contents/Frameworks/Sparkle.framework" ]] || die "QLN_FEED_URL is set, and no Sparkle.framework was staged"
    fi
    sign_item "$QLN_APP" >"$LOGS/ql-native-codesign.log" 2>&1 || { cat "$LOGS/ql-native-codesign.log" >&2; die "$QLN_APP does not sign"; }
    check_macos_target "$QLN_APP"
    codesign --verify --deep --strict "$QLN_APP" >>"$LOGS/ql-native-codesign.log" 2>&1 || { cat "$LOGS/ql-native-codesign.log" >&2; die "$QLN_APP's signature does not verify"; }
    if [[ "$request" == --fast || "$request" == bundle ]]; then check_shared_bundle; fi
    if (( can_stamp )); then
      bundle_stamp >"$stamp"
      print -r -- "$hashes" >>"$stamp"
    fi
    local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    touch "$QLN_APP"
    [[ ! -x "$lsregister" ]] || "$lsregister" -f "$QLN_APP" >/dev/null 2>&1 || true
  else
    cp -a "$QLN_SDL/lib"/libSDL3.so* "$QLN_BIN/"
    audit_no_glmt_bins
    for f in "$QLN_BIN/$QLN_EXE" "$QLN_BIN/$QLN_REF" "$QLN_BIN/libSDL3.so"; do
      if ldd "$f" | grep -E 'libGL\.|libGLX\.|libEGL\.|libGLES|libvulkan|libglmt' >&2; then
        die "${f:t} links a forbidden OpenGL/Vulkan/glmt library (above)"
      fi
    done
    for f in "$QLN_BIN/$QLN_EXE" "$QLN_BIN/$QLN_REF"; do
      if nm -u "$f" | grep -E '(^| )_?(vk[A-Za-z0-9_]*|VK[A-Za-z0-9_]*|gl[A-Z][A-Za-z0-9_]*|glX[A-Za-z0-9_]*|glmt_[A-Za-z0-9_]*|SDL_GL_[A-Za-z0-9_]*|SDL_Vulkan_[A-Za-z0-9_]*)(@|$| )' >&2; then
        die "${f:t} has forbidden undefined OpenGL/Vulkan/glmt/SDL_GL/SDL_Vulkan symbols (above)"
      fi
    done
    if nm -D --defined-only "$QLN_BIN/$QLN_REF" | grep -E ' _?[vV][kK]([A-Za-z0-9_]*|$)' >&2; then
      die "$QLN_REF exports forbidden vk/VK/Vk symbols in nm -D (above)"
    fi
    if nm "$QLN_BIN/$QLN_REF" | grep -E ' _?[vV][kK]([A-Za-z0-9_]*|$)' >&2; then
      die "$QLN_REF contains forbidden vk/VK/Vk symbols in nm (above)"
    fi
    print -r -- "ioquakezero ${IOQL_COMMIT[1,8]}, SDL3 ${IOQL_SDL3_COMMIT[1,8]}, renderermtl $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print unknown), built $(date '+%F %T') ($QLN_PLATFORM-$QLN_ARCH)" >"$QLN_APP_RES/VERSION"
  fi
  say "built: $(cat "$QLN_APP_RES/VERSION")"
}

build() {
  local tool
  local -a tools=(git cmake make cc zip rsync)
  if [[ "$UNAME_S" == Darwin ]]; then
    mac_only
    tools+=(xcrun codesign otool install_name_tool strip nm lipo plutil)
  else
    tools+=(ldd nm)
  fi
  for tool in $tools; do
    whence -p $tool >/dev/null || die "$tool is not on the PATH"
  done
  acquire_lock
  mkdir -p "$LOGS" "$QLN_WORK"
  fetch_ioquakezero
  enable_ccache
  sdl_path
  cache_publish "$QLN_SDL" compile_sdl3
  build_ioquakezero
  install_ioquakezero build
}

game_env() {
  E=(
    "QLM_PRESENT=${QLM_PRESENT:-async}"
    "QLM_ONE_ON_ITS_WAY=${QLM_ONE_ON_ITS_WAY:-1}"
    "SDL_VIDEO_MAC_FULLSCREEN_SPACES=1"
  )
  local v
  for v in QLM_PRESENT_LEAD QLM_STATS QLM_FLIP_TRACE QLM_OFFSCREEN QLM_METALLIB QLM_DEBUG \
           QLM_INPLACE_GAMMA QLM_MEMORYLESS_DEPTH QLM_FORCE_PRESENT_PASS MTL_HUD_ENABLED MTL_DEBUG_LAYER MTL_SHADER_VALIDATION SDL_VIDEODRIVER SDL_AUDIODRIVER; do
    [[ -z "${(P)v:-}" ]] || E+=("$v=${(P)v}")
  done
}

video_args() {
  if [[ "${QLN_WINDOW:-}" == <->x<-> ]]; then
    A+=(+set r_fullscreen 0 +set r_windowedMode -1 +set r_windowedWidth "${QLN_WINDOW%x*}" +set r_windowedHeight "${QLN_WINDOW#*x}")
  else
    A+=(+set r_fullscreen 2 +set r_mode -2)
  fi
  A+=(+set cl_renderer metal +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 +set logfile 2)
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
  rotate_log_file "$LOGS/ql-native.log"
  : >"$LOGS/ql-native.log"
  rotate_log_file "$LOGS/flip-trace.log"
}

ensure_linux_paks() {
  [[ "$UNAME_S" != Darwin ]] || return 0
  mkdir -p "$1/baseq3"
  ln -sf "$QLN_APP_RES/baseq3/qzbin.pk3" "$1/baseq3/qzbin.pk3"
  ln -sf "$QLN_APP_RES/baseq3/pak01.pk3" "$1/baseq3/pak01.pk3"
}

migrate_glmt_cfg() {
  local dir="${QLN_HOME}/baseq3" f rc
  for f in qzconfig.cfg repconfig.cfg; do
    [[ -f "$dir/$f" ]] || continue
    [[ -r "$dir/$f" ]] || return 1
    grep -qE '^[[:space:]]*seta[[:space:]]+(com_glmtConfigVersion|r_gl_vendor[[:space:]]+"glmt"|r_lastValidRenderer[[:space:]]+"glmt|cl_renderer[[:space:]]+"opengl1"|r_glDriver[[:space:]]+"opengl32")' "$dir/$f" || continue
    rc=0
    grep -Ev '^[[:space:]]*seta[[:space:]]+(cl_renderer|r_lastValidRenderer|r_glDriver|r_gl_renderer|r_gl_vendor|com_glmtConfigVersion|r_vbo)[[:space:]]' "$dir/$f" >"$dir/$f.tmp" || rc=$?
    if (( rc > 1 )); then
      rm -f "$dir/$f.tmp"
      return 1
    fi
    mv -f "$dir/$f.tmp" "$dir/$f"
    say "migrated legacy glmt keys out of $dir/$f"
  done
}

launch() {
  ioql_running && die "ioquakelive runs already: scripts/ql-native.zsh stop"
  rotate_logs
  mkdir -p "$QLN_HOME/baseq3"
  migrate_glmt_cfg || die "could not migrate legacy glmt cfg in $QLN_HOME/baseq3"
  ensure_linux_paks "$QLN_HOME"
  game_env
  local conf="$QLN_APP/Contents/Resources/launcher.conf"
  print -r -- "=== $(date '+%F %T') $QLN_EXE $*" >>"$LOGS/ql-native.log"
  if [[ "$UNAME_S" == Darwin && -x "$QLN_BIN/launch" && -f "$conf" ]]; then
    local e o=()
    E+=("APPLAUNCHER_PLAY=1" "QLN_DATA=$DATA" "QLN_HOME=$QLN_HOME" "QOM_LOGS=$LOGS")
    for e in "${E[@]}"; do o+=(--env "$e"); done
    ${QLN_TEST_OPEN:-open} -n -a "$QLN_APP" "${o[@]}" --args "$@" || die "macOS does not open $QLN_APP"
    return 0
  fi
  ( cd "$QLN_HOME" && env "${E[@]}" nohup "$QLN_BIN/$QLN_EXE" +set fs_basepath "$DATA" +set fs_homepath "$QLN_HOME" "$@" </dev/null >>"$LOGS/ql-native.log" 2>&1 & )
}

finish_probe_fixture() {
  local fix=$1
  mkdir -p "$fix/baseq3/fonts"
  unzip -p "$QLN_APP_RES/baseq3/pak01.pk3" fonts/notosans-latinext.ttf >"$fix/baseq3/fonts/handelgothic.ttf"
  ( cd "$fix/baseq3" && zip -q pak00.pk3 fonts/handelgothic.ttf && rm fonts/handelgothic.ttf )
  ln -sf "$QLN_APP_RES/baseq3/qzbin.pk3" "$fix/baseq3/qzbin.pk3"
  ln -sf "$QLN_APP_RES/baseq3/pak01.pk3" "$fix/baseq3/pak01.pk3"
  print -r -- "$fix"
}

prepare_probe_fixture() {
  local fix="$QLN_OFFSCREEN_HOME/probe-data"
  rm -rf "$fix"
  mkdir -p "$fix/baseq3/scripts"
  printf '// synthetic minimal fixture for headless renderermtl audit\n' >"$fix/baseq3/default.cfg"
  cat >"$fix/baseq3/scripts/gfx.shader" <<'SHADER'
white
{
	{
		map $whiteimage
		blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
		rgbGen vertex
		alphaGen vertex
	}
}
SHADER
  ( cd "$fix/baseq3" && zip -q9 -r pak00.pk3 default.cfg scripts && rm -rf default.cfg scripts )
  finish_probe_fixture "$fix"
}

prepare_3d_probe_fixture() {
  local fix="$QLN_OFFSCREEN_HOME/probe-3d-data"
  rm -rf "$fix"
  mkdir -p "$fix/baseq3"
  python3 - "$fix/baseq3/pak00.pk3" <<'PY'
import struct, sys, zipfile

out_pk3 = sys.argv[1]

def pack_lump(data):
    rem = len(data) % 4
    return data + (b"\x00" * (4 - rem) if rem else b"")

entities = (
    '{\n"classname" "worldspawn"\n}\n'
    '{\n"classname" "info_player_deathmatch"\n"origin" "-128 0 32"\n"angle" "0"\n}\n'
    '{\n"classname" "func_bobbing"\n"model" "*1"\n"height" "8"\n"speed" "2"\n"light" "140"\n"color" "1.0 0.45 0.1"\n}\n'
    '{\n"classname" "misc_portal_surface"\n"origin" "255 96 76"\n}\n'
    '\x00'
).encode("ascii")

CONTENTS_SOLID = 1
CONTENTS_FOG = 0x40
SURF_SKY = 0x4

shaders_list = [
    ("textures/qlm_test/wall", 0, CONTENTS_SOLID),
    ("textures/qlm_test/sky", SURF_SKY, CONTENTS_SOLID),
    ("textures/qlm_test/fog", 0, CONTENTS_FOG),
    ("textures/qlm_test/decal", 0, 0),
    ("textures/qlm_test/mirror", 0, 0),
]
lump_shaders = b"".join(struct.pack("<64sii", n.encode("ascii"), sf, cf) for n, sf, cf in shaders_list)

planes = [
    ( 1, 0, 0,  256), (-1, 0, 0,  256),
    ( 0, 1, 0,  256), ( 0,-1, 0,  256),
    ( 0, 0, 1,  160), ( 0, 0,-1,    0),
    ( 1, 0, 0,  288), (-1, 0, 0,  288),
    ( 0, 1, 0,  288), ( 0,-1, 0,  288),
    ( 0, 0, 1,  192), ( 0, 0,-1,   32),
    ( 1, 0, 0,  256), (-1, 0, 0,  -64),
    ( 0, 1, 0,  240), ( 0,-1, 0,  240),
    ( 0, 0, 1,  128), ( 0, 0,-1,    0),
    (-1, 0, 0, -256), ( 1, 0, 0, -256),
    ( 0,-1, 0, -256), ( 0, 1, 0, -256),
    ( 0, 0,-1, -160), ( 0, 0, 1,    0),
    ( 1, 0, 0,   60), (-1, 0, 0,  -36),
    ( 0, 1, 0,   12), ( 0,-1, 0,   12),
    ( 0, 0, 1,   68), ( 0, 0,-1,  -44),
]
lump_planes = b"".join(struct.pack("<4f", *p) for p in planes)

brushsides, brushes = [], []
def add_brush(pids, sn):
    first = len(brushsides)
    for pid in pids:
        brushsides.append((pid, sn))
    brushes.append((first, len(pids), sn))

add_brush([23, 11, 6, 7, 8, 9], 0)
add_brush([10, 22, 6, 7, 8, 9], 1)
add_brush([6, 18, 8, 9, 10, 11], 0)
add_brush([19, 7, 8, 9, 10, 11], 0)
add_brush([8, 20, 6, 7, 10, 11], 0)
add_brush([21, 9, 6, 7, 10, 11], 0)
add_brush([12, 13, 14, 15, 16, 17], 2)
add_brush([24, 25, 26, 27, 28, 29], 0)

lump_brushes = b"".join(struct.pack("<3i", *b) for b in brushes)
lump_brushsides = b"".join(struct.pack("<2i", *bs) for bs in brushsides)

verts, idxs, surfs = [], [], []
def add_tiled_faces(origin, u, v, n, nu, nv, sn, fn, lm, col=(255, 255, 255, 255)):
    for j in range(nv):
        for i in range(nu):
            fv, fi = len(verts), len(idxs)
            for dj, di in ((0, 0), (0, 1), (1, 1), (1, 0)):
                tu, tv = (i + di) / nu, (j + dj) / nv
                verts.append(struct.pack(
                    "<3f2f2f3f4B",
                    origin[0] + u[0]*tu + v[0]*tv,
                    origin[1] + u[1]*tu + v[1]*tv,
                    origin[2] + u[2]*tu + v[2]*tv,
                    tu * 4.0, tv * 4.0,
                    0.1 + tu * 0.8, 0.1 + tv * 0.8,
                    n[0], n[1], n[2],
                    col[0], col[1], col[2], col[3],
                ))
            idxs.extend([0, 2, 1, 0, 3, 2])
            surfs.append(struct.pack(
                "<12i3f3f3f3f2i",
                sn, fn, 1, fv, 4, fi, 6, lm, 0, 0, 128, 128,
                origin[0], origin[1], origin[2],
                0, 0, 0, 0, 0, 0,
                n[0], n[1], n[2], 0, 0,
            ))

add_tiled_faces((-256, -256, 0), (512, 0, 0), (0, 512, 0), (0, 0, 1), 8, 8, 0, -1, 0)
add_tiled_faces((256, -256, 0), (0, 0, 160), (0, 512, 0), (-1, 0, 0), 4, 8, 0, 0, 0)
add_tiled_faces((-256, -256, 0), (0, 512, 0), (0, 0, 160), (1, 0, 0), 2, 2, 0, -1, 0)
add_tiled_faces((-256, 256, 0), (512, 0, 0), (0, 0, 160), (0, -1, 0), 2, 2, 0, -1, 0)
add_tiled_faces((-256, -256, 0), (0, 0, 160), (512, 0, 0), (0, 1, 0), 2, 2, 0, -1, 0)
add_tiled_faces((-256, -256, 160), (0, 512, 0), (512, 0, 0), (0, 0, -1), 1, 1, 1, -1, -1)
add_tiled_faces((256, -48, 36), (0, 0, 80), (0, 96, 0), (-1, 0, 0), 1, 1, 3, -1, -1, (255, 220, 40, 255))
add_tiled_faces((255.5, 56, 36), (0, 0, 80), (0, 80, 0), (-1, 0, 0), 1, 1, 4, -1, -1, (255, 255, 255, 255))
surfs.append(struct.pack(
    "<12i3f3f3f3f2i",
    0, -1, 4, 0, 0, 0, 0, -1, 0, 0, 0, 0,
    120.0, -40.0, 64.0,
    1.0, 0.85, 0.45,
    0.0, 0.0, 0.0,
    -1.0, 0.0, 0.0, 0, 0,
))
surfs.append(struct.pack(
    "<12i3f3f3f3f2i",
    0, -1, 4, 0, 0, 0, 0, -1, 0, 0, 0, 0,
    360.0, 40.0, 64.0,
    0.4, 0.8, 1.0,
    0.0, 0.0, 0.0,
    -1.0, 0.0, 0.0, 0, 0,
))
world_surf_count = len(surfs)

add_tiled_faces((36, -12, 44), (0, 0, 24), (0, 24, 0), (-1, 0, 0), 1, 1, 3, -1, -1, (255, 140, 40, 255))
sub_surf_count = len(surfs) - world_surf_count

lump_nodes = struct.pack("<9i", 0, -1, -2, -288, -288, -32, 288, 288, 192)
lump_leafs = (
    struct.pack("<12i", -1, -1, 256, -288, -32, 288, 288, 192, 0, 0, 0, 0) +
    struct.pack("<12i", 0, 0, -288, -288, -32, 256, 288, 192, 0, world_surf_count, 0, 7)
)
lump_models = (
    struct.pack("<6f4i", -288, -288, -32, 288, 288, 192, 0, world_surf_count, 0, 7) +
    struct.pack("<6f4i", 36, -12, 44, 60, 12, 68, world_surf_count, sub_surf_count, 7, 1)
)

lm = bytearray(128 * 128 * 3)
for y in range(128):
    for x in range(128):
        o = (y * 128 + x) * 3
        lm[o]     = 180 + (x >> 2)
        lm[o + 1] = 120 + (y >> 2)
        lm[o + 2] = 60

lumps = [
    entities,
    lump_shaders,
    lump_planes,
    lump_nodes,
    lump_leafs,
    struct.pack(f"<{world_surf_count}i", *range(world_surf_count)),
    struct.pack("<7i", *range(7)),
    lump_models,
    lump_brushes,
    lump_brushsides,
    b"".join(verts),
    struct.pack(f"<{len(idxs)}i", *idxs),
    struct.pack("<64sii", b"textures/qlm_test/fog", 6, -1),
    b"".join(surfs),
    bytes(lm),
    b"",
    struct.pack("<ii4B", 1, 4, 0xff, 0, 0, 0),
    b"",
]
off = 8 + 18 * 8
directory = bytearray()
body = bytearray()
for raw in lumps:
    padded = pack_lump(raw)
    directory.extend(struct.pack("<ii", off, len(raw)))
    body.extend(padded)
    off += len(padded)
bsp_bytes = b"IBSP" + struct.pack("<i", 47) + bytes(directory) + bytes(body)

shader_txt = """textures/qlm_test/wall
{
	{
		map $lightmap
		rgbGen identity
	}
	{
		map $whiteimage
		blendFunc GL_DST_COLOR GL_ZERO
		rgbGen identity
	}
}

textures/qlm_test/sky
{
	surfaceparm noimpact
	surfaceparm nolightmap
	surfaceparm sky
	skyparms env/qlm_sky - -
}

textures/qlm_test/fog
{
	surfaceparm trans
	surfaceparm nonsolid
	surfaceparm fog
	surfaceparm nolightmap
	fogparms ( 0.15 0.45 0.85 ) 256
}

textures/qlm_test/decal
{
	polygonOffset
	{
		map $whiteimage
		rgbGen vertex
	}
}
textures/qlm_test/mirror
{
	surfaceparm nolightmap
	portal
	{
		map $whiteimage
		blendFunc GL_ONE GL_ONE
		rgbGen const ( 0.08 0.10 0.14 )
		depthWrite
	}
}

flareShader
{
	cull none
	{
		map $whiteimage
		blendFunc GL_ONE GL_ONE
		rgbGen vertex
	}
}
"""

def make_tga(w, h, r, g, b):
    hdr = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 24, 0x00)
    return hdr + bytes([b, g, r]) * (w * h)

with zipfile.ZipFile(out_pk3, "w", zipfile.ZIP_DEFLATED) as zf:
    zf.writestr("default.cfg", "// synthetic 3D BSP v47 fixture for renderermtl verification\n")
    zf.writestr("ui/hud.txt", "{\n}\n")
    zf.writestr("ui/country.txt", "US United States\nCZ Czech Republic\n")
    zf.writestr("scripts/factories.txt", '[{"id":"ffa","title":"FFA","basegt":"ffa","cvars":{}}]\n')
    zf.writestr("maps/qlm_box.bsp", bsp_bytes)
    zf.writestr("scripts/qlm_test.shader", shader_txt)
    for suf, col in [
        ("up", (30, 110, 235)),
        ("dn", (25, 60, 120)),
        ("lf", (40, 125, 240)),
        ("rt", (40, 125, 240)),
        ("ft", (45, 130, 245)),
        ("bk", (35, 115, 230)),
    ]:
        zf.writestr(f"env/qlm_sky_{suf}.tga", make_tga(16, 16, *col))
PY
  finish_probe_fixture "$fix"
}

offscreen() {
  local limit=$1 basedir=$2 homedir=$3 size=${QLN_SHOT_SIZE:-1280x720} pid waited=0 v
  shift 3
  ioql_running && die "ioquakelive runs already: scripts/ql-native.zsh stop"
  no_game
  rotate_logs
  mkdir -p "$homedir/baseq3"
  ensure_linux_paks "$homedir"
  local -a env_vars=(
    "SDL_VIDEODRIVER=dummy"
    "SDL_AUDIODRIVER=dummy"
    "QLM_OFFSCREEN=1"
  )
  for v in QLM_PRESENT QLM_ONE_ON_ITS_WAY QLM_PRESENT_LEAD QLM_STATS QLM_FLIP_TRACE QLM_METALLIB QLM_DEBUG \
           QLM_INPLACE_GAMMA QLM_MEMORYLESS_DEPTH QLM_FORCE_PRESENT_PASS MTL_DEBUG_LAYER MTL_SHADER_VALIDATION; do
    [[ -z "${(P)v:-}" ]] || env_vars+=("$v=${(P)v}")
  done
  ( cd "$homedir" && exec env "${env_vars[@]}" "$QLN_BIN/$QLN_EXE" \
      +set fs_basepath "$basedir" +set fs_homepath "$homedir" \
      +set cl_renderer metal +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 \
      +set cl_skipIntro 1 +set r_fullscreen 0 +set r_windowedMode -1 \
      +set r_windowedWidth "${size%x*}" +set r_windowedHeight "${size#*x}" \
      +set logfile 2 "$@" </dev/null >>"$LOGS/ql-native.log" 2>&1 ) &
  pid=$!
  while kill -0 $pid 2>/dev/null; do
    (( waited++ < limit * 2 )) || { kill -9 $pid 2>/dev/null; tail -40 "$LOGS/ql-native.log" >&2 || true; die "ioquakelive did not end within $limit s and was ended: $LOGS/ql-native.log"; }
    sleep 0.5
  done
  wait $pid || { tail -40 "$LOGS/ql-native.log" >&2 || true; die "ioquakelive ended with an error: $LOGS/ql-native.log"; }
}

verify_png_ui() {
  local png=$1 want_w=$2 want_h=$3
  python3 - "$png" "$want_w" "$want_h" <<'PY'
import struct, sys, zlib

path, want_w, want_h = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
data = open(path, "rb").read()
if not data.startswith(b"\x89PNG\r\n\x1a\n"):
    sys.exit(f"invalid PNG signature in {path}")
pos = 8
ihdr = None
idat = bytearray()
while pos + 8 <= len(data):
    length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
    chunk = data[pos + 8:pos + 8 + length]
    pos += 12 + length
    if ctype == b"IHDR":
        ihdr = struct.unpack(">IIBBBBB", chunk)
    elif ctype == b"IDAT":
        idat.extend(chunk)
    elif ctype == b"IEND":
        break
if not ihdr:
    sys.exit(f"missing IHDR in {path}")
w, h, bit_depth, color_type, comp, filt, interlace = ihdr
if (w, h) != (want_w, want_h):
    sys.exit(f"PNG dimensions {w}x{h} != expected {want_w}x{want_h}")
if bit_depth != 8 or color_type not in (2, 6):
    sys.exit(f"unexpected PNG format bit_depth={bit_depth} color_type={color_type}")
bpp = 3 if color_type == 2 else 4
raw = zlib.decompress(bytes(idat))
stride = w * bpp
if len(raw) < (stride + 1) * h:
    sys.exit(f"truncated PNG image data ({len(raw)} bytes)")

prev = bytearray(stride)
unique_colors = set()
non_black = 0
bright_pixels = 0
total_sampled = 0
border_rows = []
rows_rgb = []
for y in range(h):
    off = y * (stride + 1)
    ftype = raw[off]
    row = bytearray(raw[off + 1:off + 1 + stride])
    if ftype == 1:
        for i in range(bpp, stride):
            row[i] = (row[i] + row[i - bpp]) & 0xff
    elif ftype == 2:
        for i in range(stride):
            row[i] = (row[i] + prev[i]) & 0xff
    elif ftype == 3:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xff
    elif ftype == 4:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            p = a + b - c
            pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
            pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
            row[i] = (row[i] + pr) & 0xff
    elif ftype != 0:
        sys.exit(f"unsupported PNG filter type {ftype}")
    gold_hits = 0
    gold_samples = 0
    for x in range(0, w, 16):
        px = x * bpp
        r, g, b = row[px], row[px + 1], row[px + 2]
        gold_samples += 1
        if r >= 180 and g >= 130 and b <= 100:
            gold_hits += 1
    if gold_hits * 10 >= gold_samples * 8:
        border_rows.append(y)
    if (y & 1) == 0:
        row_s = []
        for x in range(0, w, 2):
            px = x * bpp
            r, g, b = row[px], row[px + 1], row[px + 2]
            row_s.append((r, g, b))
            total_sampled += 1
            if r > 8 or g > 8 or b > 8:
                non_black += 1
            if r >= 160 or g >= 160 or b >= 160:
                bright_pixels += 1
            if len(unique_colors) < 64:
                unique_colors.add((r >> 3, g >> 3, b >> 3))
        rows_rgb.append((y, row_s))
    prev = row

if non_black < 100:
    sys.exit(f"PNG appears blank/black: only {non_black}/{total_sampled} non-black pixels")
if len(unique_colors) < 4:
    sys.exit(f"PNG appears uniform/unrendered: only {len(unique_colors)} quantized RGB buckets (bright={bright_pixels})")
if bright_pixels < 50:
    sys.exit(f"PNG missing bright UI/font foreground pixels: only {bright_pixels}/{total_sampled} bright pixels")

if not border_rows or max(border_rows) < int(h * 0.45):
    sys.exit(f"console gold border missing or inverted (Y-flip?): border_rows={border_rows} for h={h}")
border_y = max(border_rows)

left_text_bright = 0
top_right_luma_sum = 0
top_right_count = 0
version_gold = 0
half_w = w // 4
three_quarter_w = (w * 3) // 8
two_third_w = w // 3
for y, row_s in rows_rgb:
    if y < border_y - 4:
        for sx in range(0, half_w):
            r, g, b = row_s[sx]
            if r >= 120 or g >= 120 or b >= 120:
                left_text_bright += 1
        if y < border_y - 40:
            for sx in range(three_quarter_w, len(row_s)):
                r, g, b = row_s[sx]
                top_right_luma_sum += (r + g + b)
                top_right_count += 1
    if border_y - 40 <= y < border_y - 2:
        for sx in range(two_third_w, len(row_s)):
            r, g, b = row_s[sx]
            if r >= 170 and g >= 120 and b <= 100:
                version_gold += 1

top_right_mean = (top_right_luma_sum / (top_right_count * 3.0)) if top_right_count else 255.0
if left_text_bright < 40:
    sys.exit(f"console left-half foreground text missing (X-mirror?): left_text_bright={left_text_bright}")
if top_right_mean > 45.0:
    sys.exit(f"console top-right backdrop too bright (blend/shader error?): mean_luma={top_right_mean:.1f}")
if version_gold < 15:
    sys.exit(f"console bottom-right version banner missing (X-mirror/Y-flip?): version_gold={version_gold}")

print(
    f"PNG OK: {w}x{h} non_black={non_black}/{total_sampled} bright={bright_pixels} "
    f"color_buckets={len(unique_colors)} border_y={border_y} left_text={left_text_bright} "
    f"top_right_luma={top_right_mean:.1f} version_gold={version_gold} ({len(data)} bytes)"
)
PY
}

verify_png_3d() {
  local png=$1 want_w=$2 want_h=$3 synthetic=$4
  python3 - "$png" "$want_w" "$want_h" "$synthetic" <<'PY'
import struct, sys, zlib

path, want_w, want_h, synthetic = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
data = open(path, "rb").read()
if not data.startswith(b"\x89PNG\r\n\x1a\n"):
    sys.exit(f"invalid PNG signature in {path}")
pos = 8
ihdr = None
idat = bytearray()
while pos + 8 <= len(data):
    length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
    chunk = data[pos + 8:pos + 8 + length]
    pos += 12 + length
    if ctype == b"IHDR":
        ihdr = struct.unpack(">IIBBBBB", chunk)
    elif ctype == b"IDAT":
        idat.extend(chunk)
    elif ctype == b"IEND":
        break
if not ihdr:
    sys.exit(f"missing IHDR in {path}")
w, h, bit_depth, color_type, comp, filt, interlace = ihdr
if (w, h) != (want_w, want_h):
    sys.exit(f"PNG dimensions {w}x{h} != expected {want_w}x{want_h}")
if bit_depth != 8 or color_type not in (2, 6):
    sys.exit(f"unexpected PNG format bit_depth={bit_depth} color_type={color_type}")
bpp = 3 if color_type == 2 else 4
raw = zlib.decompress(bytes(idat))
stride = w * bpp
if len(raw) < (stride + 1) * h:
    sys.exit(f"truncated PNG image data ({len(raw)} bytes)")

prev = bytearray(stride)
unique_colors = set()
non_black = 0
total_sampled = 0
top_r = top_g = top_b = top_n = 0
bot_r = bot_g = bot_b = bot_n = 0
for y in range(h):
    off = y * (stride + 1)
    ftype = raw[off]
    row = bytearray(raw[off + 1:off + 1 + stride])
    if ftype == 1:
        for i in range(bpp, stride):
            row[i] = (row[i] + row[i - bpp]) & 0xff
    elif ftype == 2:
        for i in range(stride):
            row[i] = (row[i] + prev[i]) & 0xff
    elif ftype == 3:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xff
    elif ftype == 4:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            p = a + b - c
            pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
            pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
            row[i] = (row[i] + pr) & 0xff
    elif ftype != 0:
        sys.exit(f"unsupported PNG filter type {ftype}")
    if (y & 1) == 0:
        in_top = y < int(h * 0.16)
        in_bot = y >= int(h * 0.80)
        for x in range(0, w, 2):
            px = x * bpp
            r, g, b = row[px], row[px + 1], row[px + 2]
            total_sampled += 1
            if r > 8 or g > 8 or b > 8:
                non_black += 1
            if len(unique_colors) < 128:
                unique_colors.add((r >> 3, g >> 3, b >> 3))
            if in_top:
                top_r += r; top_g += g; top_b += b; top_n += 1
            elif in_bot:
                bot_r += r; bot_g += g; bot_b += b; bot_n += 1
    prev = row

if non_black * 10 < total_sampled * 5:
    sys.exit(f"3D PNG mostly blank/black: {non_black}/{total_sampled} non-black pixels")
if len(unique_colors) < 8:
    sys.exit(f"3D PNG appears uniform: only {len(unique_colors)} quantized RGB buckets")

top_rgb = (top_r / top_n, top_g / top_n, top_b / top_n) if top_n else (0, 0, 0)
bot_rgb = (bot_r / bot_n, bot_g / bot_n, bot_b / bot_n) if bot_n else (0, 0, 0)
if synthetic:
    if not (top_rgb[2] > top_rgb[0] + 30.0):
        sys.exit(f"synthetic 3D skybox missing or Y-flipped at top: top_rgb={top_rgb} bot_rgb={bot_rgb}")
    if not (bot_rgb[0] > bot_rgb[2] + 20.0):
        sys.exit(f"synthetic 3D warm lightmapped floor missing or Y-flipped at bottom: top_rgb={top_rgb} bot_rgb={bot_rgb}")

print(
    f"3D PNG OK: {w}x{h} non_black={non_black}/{total_sampled} color_buckets={len(unique_colors)} "
    f"top_rgb=({top_rgb[0]:.1f},{top_rgb[1]:.1f},{top_rgb[2]:.1f}) "
    f"bot_rgb=({bot_rgb[0]:.1f},{bot_rgb[1]:.1f},{bot_rgb[2]:.1f}) ({len(data)} bytes)"
)
PY
}

verify_3d_metrics() {
  local log=$1 require_sky=$2 require_fog=$3 require_dlight=$4
  python3 - "$log" "$require_sky" "$require_fog" "$require_dlight" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
req_sky, req_fog, req_dlight = int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])

bad_val = re.findall(r"(?i)(MTLDebug[^\n]*|Metal API Validation[^\n]*|MTLGPUDebug[^\n]*|failed assertion[^\n]*|Execution of the command buffer was aborted[^\n]*|renderermtl: command buffer error[^\n]*)", text)
bad_val = [b for b in bad_val if not re.search(r"API Validation Enabled|Shader Validation Enabled", b, re.I)]
if bad_val:
    sys.exit("Metal validation error(s) detected:\n" + "\n".join(bad_val[:5]))

m = re.findall(
    r"renderermtl: shutdown complete alloc_bytes=(\d+) presenter_threads=(\d+) "
    r"frames=(\d+) draws=(\d+) alpha_uploads=(\d+) video_uploads=(\d+) "
    r"pso_total=(\d+) pso_after_frame1=(\d+) geom_max=(\d+) "
    r"vbo_allocs=(\d+) vbo_bytes=(\d+) vbo_draws=(\d+) vbo_ibo_draws=(\d+) vbo_idx=(\d+) "
    r"sky_draws=(\d+) fog_draws=(\d+) dlight_draws=(\d+)",
    text,
)
if not m:
    sys.exit("missing renderermtl 3D shutdown metrics line in log")
(alloc, threads, frames, draws, alpha_up, video_up, pso_total, pso_after1, geom_max,
 vbo_allocs, vbo_bytes, vbo_draws, vbo_ibo_draws, vbo_idx,
 sky_draws, fog_draws, dlight_draws) = map(int, m[-1])

if threads != 0:
    sys.exit(f"presenter threads leaked on shutdown: {threads}")
if frames < 2:
    sys.exit(f"expected >= 2 rendered frames, got {frames}")
if draws <= 0:
    sys.exit(f"expected > 0 draw calls, got {draws}")
if pso_total <= 0:
    sys.exit(f"expected > 0 pre-created PSOs, got {pso_total}")
if pso_after1 != 0:
    sys.exit(f"PSO creation occurred after frame 1: pso_after_frame1={pso_after1} (pso_total={pso_total})")
if vbo_allocs <= 0 or vbo_bytes <= 0:
    sys.exit(f"static GPU VBO/IBO was not allocated: vbo_allocs={vbo_allocs} vbo_bytes={vbo_bytes}")
if vbo_draws <= 0 or vbo_idx <= 0:
    sys.exit(f"r_vbo 1 did not draw through static VBO: vbo_draws={vbo_draws} vbo_idx={vbo_idx}")
if vbo_ibo_draws <= 0:
    sys.exit(f"r_vbo 1 did not draw through static GPU IBO: vbo_ibo_draws={vbo_ibo_draws} (vbo_draws={vbo_draws})")
if req_sky and sky_draws <= 0:
    sys.exit(f"expected > 0 skybox draws, got {sky_draws}")
if req_fog and fog_draws <= 0:
    sys.exit(f"expected > 0 fog draws, got {fog_draws}")
if req_dlight and dlight_draws <= 0:
    sys.exit(f"expected > 0 dlight draws, got {dlight_draws}")

stats_vbo = [
    (int(vd), int(vi), int(vb))
    for vd, vi, vb in re.findall(r"renderermtl: stats .*?vbo_draws=(\d+) vbo_ibo_draws=(\d+).*?vbo_bytes=(\d+)", text)
]
if not stats_vbo or max(vd for vd, _, _ in stats_vbo) <= 0 or max(vb for _, _, vb in stats_vbo) <= 0:
    sys.exit(f"QLM_STATS did not report positive static VBO/IBO counters: {stats_vbo}")

print(
    f"3D metrics OK: frames={frames} draws={draws} pso_total={pso_total} pso_after_frame1={pso_after1} "
    f"geom_max={geom_max / 1024.0:.1f}KB vbo_allocs={vbo_allocs} vbo_bytes={vbo_bytes} "
    f"vbo_draws={vbo_draws} vbo_ibo_draws={vbo_ibo_draws} vbo_idx={vbo_idx} "
    f"sky_draws={sky_draws} fog_draws={fog_draws} dlight_draws={dlight_draws}"
)
PY
}

verify_shot_metrics() {
  local log=$1 require_alpha=$2
  python3 - "$log" "$require_alpha" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
require_alpha = int(sys.argv[2])
m = re.findall(
    r"renderermtl: shutdown complete alloc_bytes=(\d+) presenter_threads=(\d+) "
    r"frames=(\d+) draws=(\d+) alpha_uploads=(\d+) video_uploads=(\d+) "
    r"pso_total=(\d+) pso_after_frame1=(\d+) geom_max=(\d+)",
    text,
)
if not m:
    sys.exit("missing renderermtl shutdown metrics line in log")
alloc, threads, frames, draws, alpha_up, video_up, pso_total, pso_after1, geom_max = map(int, m[-1])
max_ring = 4 * 1024 * 1024
if threads != 0:
    sys.exit(f"presenter threads leaked on shutdown: {threads}")
if frames < 2:
    sys.exit(f"expected >= 2 rendered frames, got {frames}")
if draws <= 0:
    sys.exit(f"expected > 0 draw calls, got {draws}")
if require_alpha and alpha_up <= 0:
    sys.exit(f"expected > 0 tr_font alpha_uploads, got {alpha_up}")
if pso_total <= 0:
    sys.exit(f"expected > 0 pre-created PSOs, got {pso_total}")
if pso_after1 != 0:
    sys.exit(f"PSO creation occurred after frame 1: pso_after_frame1={pso_after1} (pso_total={pso_total})")
if geom_max <= 0 or geom_max > max_ring:
    sys.exit(f"geometry ring high-water out of bounds: geom_max={geom_max} bytes (limit={max_ring})")
print(
    f"metrics OK: frames={frames} draws={draws} alpha_uploads={alpha_up} video_uploads={video_up} "
    f"pso_total={pso_total} pso_after_frame1={pso_after1} "
    f"geom_max={geom_max}B ({geom_max / 1024.0:.1f} KB <= 4096 KB)"
)
PY
}

verify_png_basic() {
  local png=$1 want_w=$2 want_h=$3 expect_grey=${4:-0}
  python3 - "$png" "$want_w" "$want_h" "$expect_grey" <<'PY'
import struct, sys, zlib

path, want_w, want_h, expect_grey = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
data = open(path, "rb").read()
if not data.startswith(b"\x89PNG\r\n\x1a\n"):
    sys.exit(f"invalid PNG signature in {path}")
pos = 8
ihdr = None
idat = bytearray()
while pos + 8 <= len(data):
    length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
    chunk = data[pos + 8:pos + 8 + length]
    pos += 12 + length
    if ctype == b"IHDR":
        ihdr = struct.unpack(">IIBBBBB", chunk)
    elif ctype == b"IDAT":
        idat.extend(chunk)
    elif ctype == b"IEND":
        break
if not ihdr:
    sys.exit(f"missing IHDR in {path}")
w, h, bit_depth, color_type, _, _, _ = ihdr
if (w, h) != (want_w, want_h):
    sys.exit(f"PNG dimensions {w}x{h} != expected {want_w}x{want_h}")
if bit_depth != 8 or color_type not in (2, 6):
    sys.exit(f"unexpected PNG format bit_depth={bit_depth} color_type={color_type}")
bpp = 3 if color_type == 2 else 4
raw = zlib.decompress(bytes(idat))
stride = w * bpp
prev = bytearray(stride)
non_black = total_sampled = max_chroma = 0
unique_colors = set()
for y in range(h):
    off = y * (stride + 1)
    ftype = raw[off]
    row = bytearray(raw[off + 1:off + 1 + stride])
    if ftype == 1:
        for i in range(bpp, stride):
            row[i] = (row[i] + row[i - bpp]) & 0xff
    elif ftype == 2:
        for i in range(stride):
            row[i] = (row[i] + prev[i]) & 0xff
    elif ftype == 3:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xff
    elif ftype == 4:
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            p = a + b - c
            pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
            pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
            row[i] = (row[i] + pr) & 0xff
    if (y & 1) == 0:
        for x in range(0, w, 2):
            px = x * bpp
            r, g, b = row[px], row[px + 1], row[px + 2]
            total_sampled += 1
            if r > 8 or g > 8 or b > 8:
                non_black += 1
            c = max(abs(r - g), abs(g - b), abs(r - b))
            if c > max_chroma:
                max_chroma = c
            if len(unique_colors) < 64:
                unique_colors.add((r >> 3, g >> 3, b >> 3))
    prev = row
if non_black * 10 < total_sampled * 3:
    sys.exit(f"PNG mostly blank/black: {non_black}/{total_sampled} non-black pixels ({path})")
if len(unique_colors) < 4:
    sys.exit(f"PNG appears uniform: {len(unique_colors)} buckets ({path})")
if expect_grey and max_chroma > 3:
    sys.exit(f"expected greyscale PNG but max_chroma={max_chroma} ({path})")
print(f"PNG OK: {w}x{h} non_black={non_black}/{total_sampled} buckets={len(unique_colors)} max_chroma={max_chroma} ({len(data)} bytes)")
PY
}

verify_png_parity() {
  local p1=$1 p2=$2 max_mae=${3:-0.01}
  python3 - "$p1" "$p2" "$max_mae" <<'PY'
import struct, sys, zlib

def read_png(path):
    data = open(path, "rb").read()
    pos = 8; ihdr = None; idat = bytearray()
    while pos + 8 <= len(data):
        ln, ct = struct.unpack(">I4s", data[pos:pos+8])
        ch = data[pos+8:pos+8+ln]; pos += 12 + ln
        if ct == b"IHDR": ihdr = struct.unpack(">IIBBBBB", ch)
        elif ct == b"IDAT": idat.extend(ch)
        elif ct == b"IEND": break
    w, h, _, ct, _, _, _ = ihdr
    bpp = 3 if ct == 2 else 4
    raw = zlib.decompress(bytes(idat)); stride = w * bpp; prev = bytearray(stride); rgb = bytearray(w * h * 3)
    for y in range(h):
        off = y * (stride + 1); ft = raw[off]; row = bytearray(raw[off+1:off+1+stride])
        if ft == 1:
            for i in range(bpp, stride): row[i] = (row[i] + row[i-bpp]) & 0xff
        elif ft == 2:
            for i in range(stride): row[i] = (row[i] + prev[i]) & 0xff
        elif ft == 3:
            for i in range(stride):
                a = row[i-bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xff
        elif ft == 4:
            for i in range(stride):
                a = row[i-bpp] if i >= bpp else 0; b = prev[i]; c = prev[i-bpp] if i >= bpp else 0
                p = a + b - c; pa, pb, pc = abs(p-a), abs(p-b), abs(p-c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xff
        if bpp == 3: rgb[y*w*3:(y+1)*w*3] = row
        else:
            for x in range(w): rgb[(y*w+x)*3:(y*w+x)*3+3] = row[x*4:x*4+3]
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
        d = abs(a[i+c] - b[i+c])
        sabs += d
        if d > maxd: maxd = d
        if d > px_d: px_d = d
    if px_d > 0: diff_px += 1
mae = sabs / len(a)
if mae > max_mae:
    sys.exit(f"PNG parity failed: MAE={mae:.6f}/255 > {max_mae}/255 (max_diff={maxd}, diff_px={diff_px}/{w1*h1})")
print(f"PNG parity OK: {w1}x{h1} MAE={mae:.6f}/255 max_diff={maxd} diff_px={diff_px}/{w1*h1}")
PY
}

verify_feature_log() {
  local log=$1 req_ql_bloom=$2 req_fused_mode=$3 req_classic_bloom=$4 req_flares=$5 req_shadows=${6:-0} req_flare_occl=${7:-0} req_present_mode=${8:-0}
  python3 - "$log" "$req_ql_bloom" "$req_fused_mode" "$req_classic_bloom" "$req_flares" "$req_shadows" "$req_flare_occl" "$req_present_mode" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
req_ql, req_fused, req_classic, req_flares, req_shadows, req_occl, req_present = [int(x) for x in sys.argv[2:9]]

bad_val = re.findall(r"(?i)(MTLDebug[^\n]*|Metal API Validation[^\n]*|MTLGPUDebug[^\n]*|failed assertion[^\n]*|Execution of the command buffer was aborted[^\n]*|renderermtl: command buffer error[^\n]*)", text)
bad_val = [b for b in bad_val if not re.search(r"API Validation Enabled|Shader Validation Enabled", b, re.I)]
if bad_val:
    sys.exit("Metal validation error(s) detected:\n" + "\n".join(bad_val[:5]))

m = re.findall(
    r"renderermtl: shutdown complete alloc_bytes=(\d+) presenter_threads=(\d+) "
    r"frames=(\d+) draws=(\d+) alpha_uploads=(\d+) video_uploads=(\d+) "
    r"pso_total=(\d+) pso_after_frame1=(\d+) geom_max=(\d+) "
    r"vbo_allocs=(\d+) vbo_bytes=(\d+) vbo_draws=(\d+) vbo_ibo_draws=(\d+) vbo_idx=(\d+) "
    r"sky_draws=(\d+) fog_draws=(\d+) dlight_draws=(\d+) "
    r"ql_bloom=(\d+) ql_bloom_fused=(\d+) classic_bloom=(\d+) "
    r"flare_dots=(\d+) screenmap_passes=(\d+) shadow_draws=(\d+) static_tex_untracked=(\d+) "
    r"present_pass=(\d+) present_bypass=(\d+) present_inplace=(\d+)",
    text,
)
if not m:
    sys.exit("missing renderermtl #26 shutdown metrics line in log")
vals = list(map(int, m[-1]))
threads, frames, draws, pso_total, pso_after1 = vals[1], vals[2], vals[3], vals[6], vals[7]
ql_bloom, ql_fused, classic_bloom, flare_dots, screenmap, shadows = vals[17:23]
present_pass, present_bypass, present_inplace = vals[24], vals[25], vals[26]
init_inplace = re.findall(r"renderermtl: init complete .*inplace_gamma=(\d+)", text)
has_inplace = bool(init_inplace and int(init_inplace[-1]) == 1)

if threads != 0:
    sys.exit(f"presenter threads leaked: {threads}")
if frames < 2 or draws <= 0:
    sys.exit(f"insufficient frames/draws: frames={frames} draws={draws}")
if pso_total <= 0 or pso_after1 != 0:
    sys.exit(f"unexpected PSO counts: pso_total={pso_total} pso_after_frame1={pso_after1}")
if req_ql and ql_bloom <= 0:
    sys.exit(f"expected ql_bloom > 0, got {ql_bloom}")
if req_fused > 0 and ql_fused <= 0:
    sys.exit(f"expected ql_bloom_fused > 0, got {ql_fused}")
if req_fused < 0 and ql_fused != 0:
    sys.exit(f"expected ql_bloom_fused == 0 (unfused), got {ql_fused}")
if req_classic and classic_bloom <= 0:
    sys.exit(f"expected classic_bloom > 0, got {classic_bloom}")
if req_flares and flare_dots <= 0:
    sys.exit(f"expected flare_dots > 0, got {flare_dots}")
if req_shadows and shadows <= 0:
    sys.exit(f"expected shadow_draws > 0, got {shadows}")
if req_occl and "flare adds:4 tests:2 renders:1" not in text:
    seen = re.findall(r"flare adds:\d+ tests:\d+ renders:\d+", text)[-3:]
    sys.exit(
        f"expected 'flare adds:4 tests:2 renders:1' (mirror+main subviews, 1 visible flare, 1 occluded); got {seen}"
    )
if req_present == 1 and present_pass <= 0:
    sys.exit(f"expected present_pass > 0, got present_pass={present_pass} present_bypass={present_bypass} present_inplace={present_inplace}")
if req_present == 2:
    if has_inplace and (present_inplace <= 0 or present_pass != 0):
        sys.exit(f"expected present_inplace > 0 and present_pass == 0, got present_pass={present_pass} present_bypass={present_bypass} present_inplace={present_inplace}")
    if not has_inplace and present_pass <= 0:
        sys.exit(f"expected fallback present_pass > 0 (inplace_gamma=0), got present_pass={present_pass} present_bypass={present_bypass} present_inplace={present_inplace}")
if req_present == 3 and (present_pass <= 0 or present_inplace != 0):
    sys.exit(f"expected fallback present_pass > 0 and present_inplace == 0, got present_pass={present_pass} present_bypass={present_bypass} present_inplace={present_inplace}")
if req_present == 4:
    if ql_fused > 0 and present_pass <= 0:
        sys.exit(f"expected present_pass > 0 when ql_bloom_fused > 0, got present_pass={present_pass} present_inplace={present_inplace}")
    if ql_fused == 0:
        if has_inplace and present_inplace <= 0:
            sys.exit(f"expected present_inplace > 0 when ql_bloom_fused == 0, got present_pass={present_pass} present_inplace={present_inplace}")
        if not has_inplace and present_pass <= 0:
            sys.exit(f"expected fallback present_pass > 0 (inplace_gamma=0), got present_pass={present_pass} present_inplace={present_inplace}")
if req_present < 0 and (present_pass != 0 or present_inplace != 0 or present_bypass <= 0):
    sys.exit(f"expected present_pass == 0, present_inplace == 0, and present_bypass > 0, got present_pass={present_pass} present_bypass={present_bypass} present_inplace={present_inplace}")

print(
    f"feature metrics OK: frames={frames} draws={draws} pso_total={pso_total} pso_after_frame1={pso_after1} "
    f"ql_bloom={ql_bloom} ql_bloom_fused={ql_fused} classic_bloom={classic_bloom} "
    f"flare_dots={flare_dots} screenmap_passes={screenmap} shadow_draws={shadows} "
    f"present_pass={present_pass} present_bypass={present_bypass} present_inplace={present_inplace}"
)
PY
}

verify_restart_log() {
  local log=$1 want_restarts=$2
  python3 - "$log" "$want_restarts" <<'PY'
import re, sys

text = open(sys.argv[1], errors="replace").read()
want = int(sys.argv[2])
inits = [(int(a), int(t)) for a, t in re.findall(r"renderermtl: init complete .*alloc_bytes=(\d+) presenter_threads=(\d+)", text)]
shuts = [(int(a), int(t)) for a, t in re.findall(r"renderermtl: shutdown complete alloc_bytes=(\d+) presenter_threads=(\d+)", text)]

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
print(f"restart-test OK: {len(inits) - 1} vid_restarts, 0 presenter threads leaked, steady alloc min={lo} max={hi} drift={drift:.2f}% (<=5%)")
PY
}

follow_logs() {
  local console="$QLN_HOME/baseq3/qconsole.log"
  say "following renderermtl engine output and qconsole log (Ctrl-C ends this, not the game)"
  mkdir -p "${console:h}" "$LOGS"
  touch "$LOGS/ql-native.log" "$console"
  exec tail -n +1 -F "$console" "$LOGS/ql-native.log"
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

collect_report_ours() {
  local f=$1 p a app_base="${QLN_APP:t}"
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
    "$QLN_APP"/*) return 0 ;;
    *.app/*)
      a=${p%%.app/*}; a=${a##*/}.app
      case "$a" in
        "Quake Live Native.app"|"QuakeLive.app"|"$app_base") return 0 ;;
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
    \( -name 'ioquakelive*' -o -name 'FirstStart*' -o -name 'Quake Live Native*' -o -name 'QuakeLive*' \) \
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
    print -r -- "No ql-native.log found."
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
    /renderermtl: init complete / {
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
    /renderermtl: stats / {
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
    /renderermtl: shutdown complete / {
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
    /renderermtl: command buffer error/ {
      cb_err++
      if (cb_err <= 5) cb_lines[cb_err] = $0
    }
    END {
      if (!inits && !sw && !shuts && !cb_err) {
        print "No renderermtl stats recorded in ql-native.log (enable Debug logging in the launcher for detailed frame stats)."
        exit 0
      }
      print "Quake Live Native session report (from ql-native.log)"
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
  local dir="$QLN_HOME/baseq3" f any=0
  for f in qzconfig.cfg repconfig.cfg; do
    [[ -f "$dir/$f" ]] || continue
    any=1
    print -r -- "[$f]"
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
          lk == "com_busywait" || lk == "com_preciseframetiming" || \
          lk == "snaps" || lk == "cl_maxpackets" || lk == "cl_timenudge" || lk == "sv_fps" || \
          lk == "in_mouse" || lk == "m_filter" || \
          lk == "cg_bob" || lk == "cg_fov" || lk == "cg_predictitems")
        if (!allow || lk ~ /password|token/) { skipped++; next }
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
      }' "$dir/$f"
    print -r -- ""
  done
  if (( ! any )); then
    print -r -- "none (no qzconfig.cfg or repconfig.cfg in QLN_HOME/baseq3)"
  fi
}

collect_gpu_errors() {
  local work=$1 skip_sys=$2
  local gpu_hours=2 gpu_lines=50 metal_lines=20 gpu_timeout=60 gpu_grace=5
  local unified_log="${QLN_COLLECT_UNIFIED_LOG:-/usr/bin/log}"
  print -r -- "GPU errors in macOS unified log, the last $gpu_hours hours (until $(date '+%F %T %z'))"
  if [[ ( "$skip_sys" == 1 || "$UNAME_S" != Darwin ) && -z "${QLN_COLLECT_UNIFIED_LOG:-}" ]]; then
    print -r -- "skipped (non-macOS or QLN_COLLECT_SKIP_SYS=1)"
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
    OR ((process == "ioquakelive.arm64" OR process == "FirstStart") AND (messageType == error OR messageType == fault)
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
    { name = $4; sub(/\[.*/, "", name); ours = (name == "ioquakelive.arm64" || name == "FirstStart") }
    name == "kernel" {
      sender = $5; if (sender !~ /^\([A-Za-z0-9_.-]+\)$/) sender = "(AGX)"
      body = $0; for (i = 1; i <= 5; i++) sub(/^[^ ]+ +/, "", body); body = tolower(body)
      kind = body ~ /restart|reset|recover/ ? "GPU restart" : body ~ /fault/ ? "GPU fault" : \
        body ~ /timeout|timed out|hang|stall/ ? "GPU timeout" : body ~ /error|fail/ ? "GPU error" : "other"
      gpu[++g] = $1 " " $2 " " $3 " kernel " sender ": " kind (body ~ /ioquakelive/ ? ", names ioquakelive" : "")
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
      s = "IOGPUMetalError: " (total + 0) " in Quake Live Native"
      if (other) s = s ", " other " in other apps"
      print s; print s >summary
      for (i = 1; i <= keys; i++) print "  " order[i] ": " n[order[i]] ", " first[order[i]] " to " last[order[i]]
      print ""
      print "Last " lines " GPU error and AGX driver lines:"
      if (!g) print "  none"
      for (i = (g > lines ? g - lines + 1 : 1); i <= g; i++) print gpu[i]
      print ""
      print "Last " mlines " other Metal errors in Quake Live Native (" (m + 0) " total):"
      if (!m) print "  none"
      for (i = (m > mlines ? m - mlines + 1 : 1); i <= m; i++) print metal[i]
    }' "$work/gpu-log"
}

collect_player_names() {
  local dir="$QLN_HOME/baseq3" f
  for f in qzconfig.cfg repconfig.cfg; do
    [[ -f "$dir/$f" ]] || continue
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
      }' "$dir/$f"
  done | LC_ALL=C awk '
    { l = tolower($0) }
    length($0) >= 2 && l !~ /^(admin|user|users|mac|test|game|guest|root|home|apple|steam|shared|quake|quakelive|metal|native|player|layer|async|error|frame|stats|window|console)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq
}

collect_redact() {
  local hosts_long=$1 hosts_short=$2 users_file=$3 full_name=$4 players_long=$5 players_short=$6 drop_chat=${7:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  QLN_R_HOME="$hpath" QLN_R_FULLNAME="$full_name" \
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
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(rconpassword|g_password|password|token)[ \t]+/)) {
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
      secret_key = "(password|rconpassword|g_password|passwd|pwd|token|ticket|session|secret|" \
        "crashreporterkey|deviceidentifierforvendor|bootsessionuuid|sleepwakeuuid)[\"\047]?[ \t]*[:=][ \t]*[\"\047]?"
      secret_value = "^[^\"\047&,; \t}]+"
      home = ENVIRON["QLN_R_HOME"]
      fullname = ENVIRON["QLN_R_FULLNAME"]
      split("admin user users mac test game guest root home apple steam shared quake quakelive metal native", w, " ")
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

collect_leak_check() {
  local file=$1 hosts_long=$2 hosts_short=$3 users_file=$4 full_name=$5 players_long=$6 players_short=$7 check_chat=${8:-0}
  local hpath="${HOME:-}"
  [[ "$hpath" == "/" ]] || hpath="${hpath%/}"
  QLN_R_HOME="$hpath" QLN_R_FULLNAME="$full_name" \
  LC_ALL=C awk -v hlong="$hosts_long" -v hshort="$hosts_short" -v ufile="$users_file" \
      -v plong="$players_long" -v pshort="$players_short" -v chkchat="$check_chat" '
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
      while (match(ls, /(password|rconpassword|g_password|token)["\047]?[ \t]*[:=][ \t]*["\047]?/)) {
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
      while (match(ls, /(^|[ \t;])(seta?[ \t]+)?(rconpassword|g_password|password|token)[ \t]+/)) {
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
      home = ENVIRON["QLN_R_HOME"]
      fullname = ENVIRON["QLN_R_FULLNAME"]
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
        print -r -- "[Quake Live Native: trimmed to header + last $((max_bytes / 1000000)) MB of ${src:t}]"
      else
        print -r -- "[Quake Live Native: only the last $((max_bytes / 1000000)) MB of ${src:t}]"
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
  local name="Quake-Live-Native-logs-$(date +%Y-%m-%d-%H%M)"
  local work
  work=$(mktemp -d "${TMPDIR:-/tmp}/qln-collect.XXXXXX") || die "could not create temporary directory"
  trap "rm -rf -- ${(q)work}" EXIT
  trap "rm -rf -- ${(q)work}; exit 130" INT
  trap "rm -rf -- ${(q)work}; exit 143" TERM

  local out="$work/$name"
  mkdir -p "$out/logs" "$out/crash-reports"

  local diag_dir="${QLN_DIAG_DIR:-${HOME:-}/Library/Logs/DiagnosticReports}"
  local skip_sys="${QLN_COLLECT_SKIP_SYS:-0}"
  local cur_user="${QLN_COLLECT_USER:-${USER:-}}"
  local id_user
  id_user=$(id -un 2>/dev/null || true)
  local full_name="${QLN_COLLECT_FULLNAME:-}"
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
    [[ -z "${QLN_COLLECT_HOSTNAME:-}" ]] || print -r -- "$QLN_COLLECT_HOSTNAME"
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
    l !~ /^(admin|user|users|test|game|guest|root|home|apple|steam|shared|quake|quakelive|metal|native)$/ {
      print length($0) "\t" $0
    }' | sort -rn | cut -f2- | uniq >"$work/hosts"
  LC_ALL=C awk 'length($0) >= 4' "$work/hosts" >"$hosts_long"
  LC_ALL=C awk 'length($0) < 4' "$work/hosts" >"$hosts_short"

  local f i
  for f in "$LOGS/ql-native.log" "$LOGS/ql-native.log.1" "$LOGS/ql-native.log.2" "$LOGS/ql-native.log.3" "$LOGS/ql-native.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 20 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1
  done
  for f in "$LOGS/flip-trace.log" "$LOGS/flip-trace.log.1" "$LOGS/flip-trace.log.2" "$LOGS/flip-trace.log.3" "$LOGS/flip-trace.log.4"; do
    collect_add_log "$f" "$out/logs/${f:t}" 5000000 5 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0
  done
  collect_add_log "$QLN_HOME/baseq3/qconsole.log" "$out/logs/qconsole.log" 5000000 0 "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 1

  [[ ! -f "$QLN_PREFS_CONF" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$QLN_PREFS_CONF" >"$out/prefs.conf"
  [[ ! -f "$QLN_SOURCE_CONF" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$QLN_SOURCE_CONF" >"$out/source.conf"
  local ver_file=""
  if [[ -f "$QLN_APP/Contents/Resources/VERSION" ]]; then
    ver_file="$QLN_APP/Contents/Resources/VERSION"
  elif [[ -f "$QLN_APP_RES/VERSION" ]]; then
    ver_file="$QLN_APP_RES/VERSION"
  fi
  [[ -z "$ver_file" ]] || collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 <"$ver_file" >"$out/VERSION"

  collect_session_report "$LOGS/ql-native.log" | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/session-report.txt"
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

  collect_gpu_errors "$work" "$skip_sys" | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/gpu-errors.txt"

  local plist="$QLN_APP/Contents/Info.plist"
  {
    print -r -- "Quake Live Native logs, collected $(date '+%F %T %z')"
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
    print -r -- "Bundle: $([[ -d "$QLN_APP" ]] && print present || print absent), exe=$([[ -x "$QLN_APP/Contents/MacOS/$QLN_EXE" ]] && print yes || print no), FirstStart=$([[ -x "$QLN_APP/Contents/MacOS/FirstStart" ]] && print yes || print no), metallib=$([[ -f "$QLN_APP/Contents/Resources/renderermtl.metallib" ]] && print yes || print no)"
    print -r -- "Data: ready=$(has_data "$QLN_CURRENT" && print 1 || print 0), source=$(conf_get source), label=$(conf_get source_label)"
    print -r -- "Prefs: metal_hud=$(pref_get metal_hud), fps=$(pref_get fps), skip_launcher=$(pref_get skip_launcher), debug_logging=$(pref_get debug_logging)"
    if [[ "$UNAME_S" == Darwin && "$skip_sys" != 1 ]]; then
      if [[ -d "$QLN_APP" ]]; then
        local cs
        if cs=$(codesign --verify --deep --strict "$QLN_APP" 2>&1); then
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
      print -r -- "System probes: skipped (non-macOS or QLN_COLLECT_SKIP_SYS=1)"
    fi
    if [[ -z "${QLN_SCREEN_LIMIT:-}" ]]; then
      print -r -- "Display limit now: not known (Collect Logs ran without the app, which reads it)"
    else
      print -r -- "$QLN_SCREEN_LIMIT" | LC_ALL=C awk '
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
      print -r -- "Running Quake Live Native processes (name only):"
      ps -axww -o pid=,etime=,rss=,comm= 2>/dev/null | LC_ALL=C awk '/ioquakelive|FirstStart|Quake Live Native|steam_osx/ && !/awk|collect-logs/' || true
    fi
  } 2>&1 | collect_redact "$hosts_long" "$hosts_short" "$users_file" "$full_name" "$players_long" "$players_short" 0 >"$out/system-info.txt"

  : >"$work/leaks"
  local rel chk_chat
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    f="$out/$rel"
    chk_chat=0
    case "$rel" in
      logs/ql-native.log|logs/ql-native.log.[1-4]|logs/qconsole.log) chk_chat=1 ;;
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

verify() {
  local base=origin/quake/ql-metal dry=0 changed f scope
  local -aU scopes gates
  local -a all=(source bundle release firststart renderer shaders docs)
  while (( $# )); do
    case "$1" in
      --dry-run) dry=1; shift ;;
      --base) base=${2:?verify: missing base}; shift 2 ;;
      --scope)
        shift
        [[ $# -gt 0 && "$1" != -* ]] || die "verify: missing scope"
        while (( $# )) && [[ "$1" != -* ]]; do
          scope=${1//,/ }
          scopes+=(${=scope})
          shift
        done
        (( $#scopes )) || die "verify: empty scope" ;;
      *) die "verify: unknown option $1" ;;
    esac
  done
  (( $#scopes )) || scopes=(full)
  for scope in $scopes; do
    case "$scope" in
      full) gates+=($all) ;;
      auto)
        changed=$(git -C "$ROOT" diff --no-renames --name-only --end-of-options "$base...HEAD" --)
        for f in "${(@f)changed}"; do
          case "$f" in
            scripts/*release*|release/*) gates+=(bundle release) ;;
            docs/*|*.md|'') gates+=(docs) ;;
            app/*) gates+=(bundle firststart) ;;
            renderermtl/shaders*|renderermtl/mtl_shaders.*|renderermtl/tools/*) gates+=(renderer shaders) ;;
            renderermtl/*|scripts/check-mtl-shim.zsh) gates+=(renderer) ;;
            scripts/check-mtl-shaders.zsh) gates+=(shaders) ;;
            patches/ioquakezero/*) gates+=(source renderer shaders) ;;
            scripts/test-ql-native-source.zsh) gates+=(source) ;;
            scripts/test-ql-native-bundle.zsh|glmt/host/*|scripts/platform.zsh) gates+=(bundle) ;;
            *) gates+=(source bundle release renderer shaders) ;;
          esac
        done ;;
      *) (( ${all[(Ie)$scope]} )) || die "verify: unknown scope $scope"
         gates+=("$scope") ;;
    esac
  done
  say "verify scopes: $gates"
  (( dry )) && return 0
  local script="$ROOT/scripts/ql-native.zsh"
  if (( ${gates[(Ie)docs]} )); then
    local -a range=()
    (( ! ${scopes[(Ie)auto]} )) || range=("$base...HEAD")
    git -C "$ROOT" diff --check --end-of-options "$range[@]" -- docs '*.md'
  fi
  if (( ${gates[(Ie)source]} )); then "$ROOT/scripts/test-ql-native-source.zsh"; fi
  if (( ${gates[(Ie)bundle]} )); then "$ROOT/scripts/test-ql-native-bundle.zsh"; fi
  if (( ${gates[(Ie)release]} )) && [[ -f "$ROOT/scripts/test-release.zsh" ]]; then
    "$ROOT/scripts/test-release.zsh" quakelive-native
  fi
  if (( ${gates[(Ie)firststart]} )) && [[ "$UNAME_S" == Darwin ]]; then
    acquire_lock
    mkdir -p "$LOGS"
    build_firststart
    release_lock
    export QLN_FIRSTSTART="${QLN_FIRSTSTART:-$ROOT/app/.build}"
  fi
  if (( ${gates[(Ie)renderer]} || ${gates[(Ie)shaders]} )); then
    export QLN_APP="$QLN_WORK/Verify.app" QLN_FIRSTSTART="${QLN_FIRSTSTART:-0}"
    "$script" build
  fi
  if (( ${gates[(Ie)shaders]} )); then
    "$ROOT/scripts/check-mtl-shaders.zsh" "$QLN_SRC"
    if [[ "$UNAME_S" == Darwin ]]; then
      acquire_lock
      no_game
      make -C "$ROOT/renderermtl/tools" check OUT_DIR="$QLN_WORK/tools" METALLIB="$QLN_APP/Contents/Resources/renderermtl.metallib"
      release_lock
    fi
  fi
  if (( ${gates[(Ie)renderer]} )); then
    "$ROOT/scripts/check-mtl-shim.zsh" "$QLN_SRC"
    "$script" shot
    QLN_SYNTHETIC=1 "$script" shot qlm_box ffa
    QLN_SYNTHETIC=1 "$script" feature-check qlm_box ffa
    "$script" restart-test
  fi
}

case "${1:-}" in
  verify)
    shift
    verify "$@" ;;
  fetch)
    acquire_lock
    mkdir -p "$LOGS" "$QLN_WORK"
    fetch_ioquakezero ;;
  build)
    build ;;
  install)
    acquire_lock
    mkdir -p "$LOGS" "$QLN_WORK"
    sdl_path
    install_ioquakezero ;;
  bundle)
    [[ $# == 1 || ( $# == 2 && "$2" == --fast ) ]] || die "usage: ql-native.zsh bundle [--fast]"
    mac_only
    acquire_lock
    no_game
    QLN_BUNDLE=shared
    mkdir -p "$LOGS"
    sdl_path
    install_ioquakezero "${2:-bundle}" ;;
  bundle-conf)
    QLN_FIRSTSTART="${QLN_FIRSTSTART:-0}"
    write_bundle ;;
  bundle-window)
    put_firststart "${2:?usage: ql-native.zsh bundle-window <bundle>}" || die "no built first-start window (QLN_FIRSTSTART=<its build folder>)" ;;
  source)
    data_status ;;
  use)
    shift
    use_source "$@" ;;
  check)
    [[ "${2:-}" == folder ]] || die "usage: ql-native.zsh check folder <dir>"
    check_folder "${3:-}" ;;
  apply-defaults)
    (( $# == 1 )) || die "usage: ql-native.zsh apply-defaults"
    apply_defaults ;;
  import-config)
    shift
    (( $# <= 1 )) || die "usage: ql-native.zsh import-config [dir]"
    import_config "${1:-}" ;;
  prefs)
    shift
    cmd_prefs "$@" ;;
  collect-logs)
    shift
    (( $# <= 1 )) || die "usage: ql-native.zsh collect-logs [dest_dir]"
    collect_logs "${1:-}" ;;
  daily-check)
    daily_check "${2:-}" "${3:-}" ;;
  play)
    mac_only; need_built; need_data; shift
    A=(); video_args
    launch "${A[@]}" "$@"
    say "ioquakezero is starting (data: $DATA, capped at $QLN_FPS fps; logs: scripts/ql-native.zsh logs)" ;;
  debug)
    mac_only; need_built; need_data; shift
    export QLM_DEBUG=1 QLM_STATS="${QLM_STATS:-250}" MTL_HUD_ENABLED="${MTL_HUD_ENABLED:-1}"
    A=(); video_args
    launch "${A[@]}" +set developer 1 "$@"
    say "ioquakezero is starting in debug (data: $DATA, capped at $QLN_FPS fps)"
    say "logs: $LOGS/ql-native.log, $QLN_HOME/baseq3/qconsole.log" ;;
  shot)
    need_built
    acquire_lock
    shift
    if (( $# >= 1 )); then
      local map=$1
      local factory=ffa
      shift
      if (( $# >= 1 )) && [[ "$1" != [+-]* ]]; then
        factory=$1
        shift
      fi
      local -a extra_args=("$@")
      local synthetic=0
      DATA=$(data_dir)
      if [[ "${QLN_SYNTHETIC:-0}" == "1" || ( "$map" == "qlm_box" && -z "$DATA" ) ]]; then
        basedir=$(prepare_3d_probe_fixture)
        synthetic=1
        say "using synthetic 3D BSP v47 fixture ($basedir, map=$map, factory=$factory)"
      else
        need_data
        basedir="$DATA"
      fi
      if [[ "$UNAME_S" == Darwin ]]; then
        local shot_size="${QLN_SHOT_SIZE:-1280x720}"
        local shot_png="$QLN_OFFSCREEN_HOME/baseq3/screenshots/qlm_${map}.png"
        local trace_file="$QLN_OFFSCREEN_HOME/qlm-shot-${map}-flip.trace"
        local -a run_cmds=()
        local req_sky=0 req_fog=0 req_dlight=0
        rm -f "$shot_png" "$trace_file"
        if (( synthetic )); then
          req_sky=1
          req_fog=1
          req_dlight=1
          run_cmds=(
            +set r_vbo 1 +set r_dynamiclight 1
            "${extra_args[@]}"
            +devmap "$map" "$factory" +wait 20
            +set r_dlightMode 1 +wait 25
            +set r_dlightMode 0 +wait 15
            +set r_dlightMode 1 +wait 15
            +screenshotPNG "qlm_${map}" +wait 5 +gfxinfo +quit
          )
        else
          run_cmds=(
            +set r_vbo 1 +set r_dynamiclight 1
            "${extra_args[@]}"
            +devmap "$map" "$factory" +wait 200
            +screenshotPNG "qlm_${map}" +wait 5 +gfxinfo +quit
          )
        fi
        QLM_STATS="${QLM_STATS:-10}" QLM_FLIP_TRACE="$trace_file" \
          offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" "${run_cmds[@]}"
        grep -qE 'Trying to load "metal[^"]*\.dylib"' "$LOGS/ql-native.log" || die "metal renderer dylib was not loaded: $LOGS/ql-native.log"
        grep -q 'renderermtl: init complete' "$LOGS/ql-native.log" || die "renderermtl native Metal backend did not initialize: $LOGS/ql-native.log"
        ! grep -q 'renderermtl-null' "$LOGS/ql-native.log" || die "Darwin build unexpectedly ran renderermtl-null: $LOGS/ql-native.log"
        [[ -f "$shot_png" ]] || { tail -80 "$LOGS/ql-native.log" >&2 || true; die "off-screen 3D screenshotPNG was not written at $shot_png: $LOGS/ql-native.log"; }
        verify_png_3d "$shot_png" "${shot_size%x*}" "${shot_size#*x}" "$synthetic" || { tail -80 "$LOGS/ql-native.log" >&2 || true; die "3D PNG verification failed for $shot_png"; }
        verify_3d_metrics "$LOGS/ql-native.log" "$req_sky" "$req_fog" "$req_dlight" || { tail -80 "$LOGS/ql-native.log" >&2 || true; die "3D metrics/validation check failed: $LOGS/ql-native.log"; }
        [[ -s "$trace_file" ]] || die "QLM_FLIP_TRACE file was not written at $trace_file"
        python3 "$SHARED/applauncher/flipread.py" --window 4 "$trace_file" || die "../shared/applauncher/flipread.py failed on $trace_file"
        say "macOS Metal off-screen 3D shot ($map / $factory) passed ($shot_png, $LOGS/ql-native.log)"
        grep -E 'found [0-9]+ VBO surfaces|renderermtl: (init|stats|shutdown)' "$LOGS/ql-native.log" | tail -12 || true
      else
        offscreen 60 "$basedir" "$QLN_OFFSCREEN_HOME" \
          +set r_vbo 1 +set r_dynamiclight 1 \
          "${extra_args[@]}" \
          +devmap "$map" "$factory" +wait 20 +set r_dlightMode 1 +wait 25 +set r_dlightMode 0 +wait 15 +gfxinfo +quit
        grep -qE 'Trying to load "metal[^"]*\.(so|dylib)"' "$LOGS/ql-native.log" || die "metal renderer DLL was not loaded: $LOGS/ql-native.log"
        grep -q 'renderermtl-null' "$LOGS/ql-native.log" || die "renderermtl-null did not report in log: $LOGS/ql-native.log"
        grep -qE 'found [0-9]+ VBO surfaces' "$LOGS/ql-native.log" || die "static VBO surfaces were not built on Linux: $LOGS/ql-native.log"
        grep -qE 'renderermtl-null shutdown: .*indexed=[1-9][0-9]*.*vbos=[1-9]' "$LOGS/ql-native.log" || die "mtl_null did not record static VBO/IBO indexed draws: $LOGS/ql-native.log"
        say "headless Linux 3D VBO/IBO shot ($map / $factory) passed ($LOGS/ql-native.log)"
        grep -E 'found [0-9]+ VBO surfaces|renderermtl-null shutdown:' "$LOGS/ql-native.log" | tail -6 || true
      fi
    else
      DATA=$(data_dir)
      if [[ -n "$DATA" && "${QLN_SYNTHETIC:-0}" != "1" ]]; then
        basedir="$DATA"
      else
        basedir=$(prepare_probe_fixture)
        say "using synthetic minimal fixture ($basedir)"
      fi
      if [[ "$UNAME_S" == Darwin ]]; then
        local shot_size="${QLN_SHOT_SIZE:-1280x720}"
        local shot_png="$QLN_OFFSCREEN_HOME/baseq3/screenshots/qlm_ui.png"
        local trace_file="$QLN_OFFSCREEN_HOME/qlm-shot-flip.trace"
        local require_alpha=1
        rm -f "$shot_png" "$trace_file"
        QLM_STATS="${QLM_STATS:-10}" QLM_FLIP_TRACE="$trace_file" \
          offscreen 90 "$basedir" "$QLN_OFFSCREEN_HOME" \
          +set sv_cheats 1 +set r_clear 1 \
          +set con_speed 9999 +set cl_renderer opengl1 +cl_renderer \
          +wait 2 +toggleconsole +wait 25 \
          +echo "RENDERERMTL_UI_CHECK 0123456789 ABCDEFGHIJKLMNOPQRSTUVWXYZ" \
          +wait 2 +screenshotPNG qlm_ui +wait 5 +gfxinfo +quit
        grep -qE 'Trying to load "metal[^"]*\.dylib"' "$LOGS/ql-native.log" || die "metal renderer dylib was not loaded: $LOGS/ql-native.log"
        grep -qE '"cl_renderer" is:"metal(\^7)?"' "$LOGS/ql-native.log" || die "cl_renderer is not locked to metal: $LOGS/ql-native.log"
        grep -q 'renderermtl: init complete' "$LOGS/ql-native.log" || die "renderermtl native Metal backend did not initialize: $LOGS/ql-native.log"
        ! grep -q 'renderermtl-null' "$LOGS/ql-native.log" || die "Darwin build unexpectedly ran renderermtl-null: $LOGS/ql-native.log"
        grep -qE 'renderermtl: stats frames=[0-9]+ fps=[0-9.]+ gpu_avg=[0-9.]+ms.*alloc=' "$LOGS/ql-native.log" || die "QLM_STATS did not log cleanly: $LOGS/ql-native.log"
        [[ -f "$shot_png" ]] || die "off-screen screenshotPNG was not written at $shot_png: $LOGS/ql-native.log"
        verify_png_ui "$shot_png" "${shot_size%x*}" "${shot_size#*x}" || die "PNG verification failed for $shot_png"
        verify_shot_metrics "$LOGS/ql-native.log" "$require_alpha" || die "renderermtl shot metrics check failed: $LOGS/ql-native.log"
        [[ -s "$trace_file" ]] || die "QLM_FLIP_TRACE file was not written at $trace_file"
        python3 "$SHARED/applauncher/flipread.py" --window 4 "$trace_file" || die "../shared/applauncher/flipread.py failed on $trace_file"
        say "macOS Metal off-screen 2D UI/font/console shot + metrics + flipread passed ($shot_png, $LOGS/ql-native.log)"
        grep -E 'Trying to load "metal|cl_renderer|VK_VENDOR:|VK_RENDERER:|VK_VERSION:|renderermtl:' "$LOGS/ql-native.log" | head -18 || true
      else
        offscreen 60 "$basedir" "$QLN_OFFSCREEN_HOME" +set developer 1 +set cl_renderer opengl1 +cl_renderer +wait 15 +gfxinfo +quit
        grep -qE 'Trying to load "metal[^"]*\.(so|dylib)"' "$LOGS/ql-native.log" || die "metal renderer DLL was not loaded: $LOGS/ql-native.log"
        grep -qE '"cl_renderer" is:"metal(\^7)?"' "$LOGS/ql-native.log" || die "cl_renderer is not locked to metal: $LOGS/ql-native.log"
        grep -q 'renderermtl-null' "$LOGS/ql-native.log" || die "renderermtl-null did not report in log: $LOGS/ql-native.log"
        ! grep -q 'R_InitFonts: default font .* missing' "$LOGS/ql-native.log" || die "default font missing in UI shot"
        say "headless renderermtl shot passed ($LOGS/ql-native.log)"
        grep -E 'Trying to load "metal|cl_renderer|VK_VENDOR:|VK_RENDERER:|VK_VERSION:|renderermtl' "$LOGS/ql-native.log" | head -12 || true
      fi
    fi ;;
  feature-check)
    need_built
    acquire_lock
    shift
    local map="${1:-qlm_box}"
    local factory="${2:-ffa}"
    local synthetic=0
    DATA=$(data_dir)
    if [[ "${QLN_SYNTHETIC:-0}" == "1" || ( "$map" == "qlm_box" && -z "$DATA" ) ]]; then
      basedir=$(prepare_3d_probe_fixture)
      synthetic=1
      say "feature-check using synthetic 3D BSP v47 fixture ($basedir, map=$map, factory=$factory)"
    else
      need_data
      basedir="$DATA"
      say "feature-check using retail data ($basedir, map=$map, factory=$factory)"
    fi
    local shot_size="${QLN_SHOT_SIZE:-1280x720}"
    local w="${shot_size%x*}" h="${shot_size#*x}"
    local wait_load=25
    (( synthetic )) || wait_load=180

    if [[ "$UNAME_S" == Darwin ]]; then
      local sdir="$QLN_OFFSCREEN_HOME/baseq3/screenshots"
      local ldir="$QLN_OFFSCREEN_HOME/baseq3/levelshots"
      local vdir="$QLN_OFFSCREEN_HOME/baseq3/videos"
      local ddir="$QLN_OFFSCREEN_HOME/baseq3/demos"
      rm -rf "$sdir"/qlm_feat_*(N) "$ldir/${map}.tga" "$vdir"/qlm_feat_vid.*(N) "$ddir"/qlm_feat_demo.dm_*(N) \
             "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"

      local -a p1_extra=()
      (( synthetic )) && p1_extra=(+set r_speeds 6)
      say "feature-check 1/6: QL bloom (fused) + mirror/flares + TGA/JPG/PNG/levelshot/video capture"
      QLM_FORCE_PRESENT_PASS=1 offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set r_enablePostProcess 1 +set r_enableBloom 1 +set r_ext_multisample 0 \
        +set r_colorBlind 2 +set r_flares 1 +set cl_aviFrameRate 30 +set g_synchronousClients 1 "${p1_extra[@]}" \
        +devmap "$map" "$factory" +wait "$wait_load" \
        +screenshot qlm_feat_tga +wait 2 \
        +screenshotJPEG qlm_feat_jpg +wait 2 \
        +screenshotPNG qlm_feat_qlbloom +wait 2 \
        +screenshot levelshot +wait 2 \
        +record qlm_feat_demo +wait 40 +stoprecord +wait 2 +quit
      verify_png_basic "$sdir/qlm_feat_qlbloom.png" "$w" "$h" 0 || die "feature-check 1/6 PNG failed"
      [[ -s "$sdir/qlm_feat_tga.tga" ]] || die "screenshot TGA missing: $sdir/qlm_feat_tga.tga"
      [[ -s "$sdir/qlm_feat_jpg.jpg" ]] || die "screenshotJPEG JPG missing: $sdir/qlm_feat_jpg.jpg"
      [[ -s "$ldir/${map}.tga" ]] || die "levelshot TGA missing: $ldir/${map}.tga"
      local req_flares=0 req_fused=0 req_occl=0 req_p1_present=4
      (( synthetic )) && { req_flares=1; req_fused=1; req_occl=1; req_p1_present=1; }
      verify_feature_log "$LOGS/ql-native.log" 1 "$req_fused" 0 "$req_flares" 0 "$req_occl" "$req_p1_present" || die "feature-check 1/6 metrics failed"

      rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
      offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set cl_aviFrameRate 30 \
        +demo qlm_feat_demo +video qlm_feat_vid +wait 15 +stopvideo +wait 2 +quit
      local vid_file=""
      if [[ -s "$vdir/qlm_feat_vid.mp4" ]]; then
        vid_file="$vdir/qlm_feat_vid.mp4"
      elif [[ -s "$vdir/qlm_feat_vid.avi" ]]; then
        vid_file="$vdir/qlm_feat_vid.avi"
      fi
      [[ -n "$vid_file" ]] || die "video output missing under $vdir/qlm_feat_vid.{mp4,avi}: $LOGS/ql-native.log"
      verify_feature_log "$LOGS/ql-native.log" 0 0 0 0 0 0 0 || die "feature-check 1b video capture metrics failed"
      say "video capture OK: $vid_file ($(wc -c < "$vid_file" | tr -d ' ') bytes)"

      rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
      say "feature-check 2/6: QL bloom unfused 2-pass + r_showtris 1 + r_gamma 1.3 + r_greyscale 1 (in-place gamma)"
      QLM_FORCE_PRESENT_PASS=1 offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set r_enablePostProcess 1 +set r_enableBloom 1 +set r_bloomFusion 0 +set r_bloomPasses 2 \
        +set r_ext_multisample 0 +set r_gamma 1.3 +set r_greyscale 1 +set r_showtris 1 \
        +devmap "$map" "$factory" +wait "$wait_load" \
        +screenshotPNG qlm_feat_grey +wait 4 +quit
      verify_png_basic "$sdir/qlm_feat_grey.png" "$w" "$h" 1 || die "feature-check 2/6 greyscale PNG failed"
      verify_feature_log "$LOGS/ql-native.log" 1 -1 0 0 0 0 2 || die "feature-check 2/6 metrics failed"

      rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
      local -a p3_pre=() p3_post=()
      local req_shadows=0
      if (( synthetic )); then
        say "feature-check 3/6: classic r_bloom 1 + MSAA 4x (in-place gamma)"
      else
        say "feature-check 3/6: classic r_bloom 1 + MSAA 4x + cg_shadows 2 (in-place gamma)"
        p3_pre=(+set cg_shadows 2)
        p3_post=(+addbot sarge +addbot visor)
        req_shadows=1
      fi
      QLM_FORCE_PRESENT_PASS=1 offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set r_enablePostProcess 1 +set r_enableBloom 0 +set r_bloom 1 \
        +set r_ext_multisample 4 "${p3_pre[@]}" \
        +devmap "$map" "$factory" "${p3_post[@]}" +wait "$wait_load" \
        +screenshotPNG qlm_feat_msaa +wait 4 +quit
      verify_png_basic "$sdir/qlm_feat_msaa.png" "$w" "$h" 0 || die "feature-check 3/6 MSAA+bloom PNG failed"
      verify_feature_log "$LOGS/ql-native.log" 0 0 1 0 "$req_shadows" 0 2 || die "feature-check 3/6 metrics failed"

      rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
      say "feature-check 4/6: r_renderScale 2 (640x360) + QL bloom (presentColor fallback)"
      QLM_FORCE_PRESENT_PASS=1 offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set r_enablePostProcess 1 +set r_enableBloom 1 +set r_ext_multisample 0 \
        +set r_renderScale 2 +set r_renderWidth 640 +set r_renderHeight 360 \
        +devmap "$map" "$factory" +wait "$wait_load" \
        +screenshotPNG qlm_feat_scale +wait 4 +quit
      verify_png_basic "$sdir/qlm_feat_scale.png" 640 360 0 || die "feature-check 4/6 renderScale PNG failed"
      verify_feature_log "$LOGS/ql-native.log" 1 0 0 0 0 0 3 || die "feature-check 4/6 metrics failed"

      local strength shot_name present_mode
      for strength shot_name present_mode in 0 neutral -1 100 color 2; do
        rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
        say "feature-check 5/6: 1:1 present with color filter strength $strength"
        QLM_FORCE_PRESENT_PASS=1 offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
          +set r_vbo 1 +set r_enablePostProcess 0 +set r_enableBloom 0 +set r_overBrightBits 0 +set r_gamma 1.0 +set r_greyscale 0 \
          +set r_colorBlind 1 +set r_colorBlindStrength "$strength" +devmap "$map" "$factory" +wait "$wait_load" \
          +screenshotPNG "qlm_feat_$shot_name" +wait 4 +quit
        verify_png_basic "$sdir/qlm_feat_$shot_name.png" "$w" "$h" 0 || die "feature-check 5/6 $shot_name PNG failed"
        verify_feature_log "$LOGS/ql-native.log" 0 0 0 0 0 0 "$present_mode" || die "feature-check 5/6 $shot_name metrics failed"
      done

      rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
      say "feature-check 6/6: r_enablePostProcess 0 + r_gamma 1.5 + r_overBrightBits 1 + r_greyscale 1 (in-place vs fallback parity)"
      QLM_FORCE_PRESENT_PASS=1 QLM_INPLACE_GAMMA=1 offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set r_enablePostProcess 0 +set r_enableBloom 0 +set r_ext_multisample 0 +set r_overBrightBits 1 +set r_gamma 1.5 +set r_greyscale 1 \
        +set cg_drawFPS 0 +set cg_drawTimer 0 +set con_notifytime 0 \
        +devmap "$map" "$factory" +wait "$wait_load" \
        +screenshotPNG qlm_feat_gamma_inplace +wait 4 +quit
      verify_png_basic "$sdir/qlm_feat_gamma_inplace.png" "$w" "$h" 1 || die "feature-check 6/6 in-place gamma PNG failed"
      verify_feature_log "$LOGS/ql-native.log" 0 0 0 0 0 0 2 || die "feature-check 6/6 in-place gamma metrics failed"

      rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
      QLM_FORCE_PRESENT_PASS=1 QLM_INPLACE_GAMMA=0 offscreen 120 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set r_enablePostProcess 0 +set r_enableBloom 0 +set r_ext_multisample 0 +set r_overBrightBits 1 +set r_gamma 1.5 +set r_greyscale 1 \
        +set cg_drawFPS 0 +set cg_drawTimer 0 +set con_notifytime 0 \
        +devmap "$map" "$factory" +wait "$wait_load" \
        +screenshotPNG qlm_feat_gamma_fallback +wait 4 +quit
      verify_png_basic "$sdir/qlm_feat_gamma_fallback.png" "$w" "$h" 1 || die "feature-check 6/6 fallback gamma PNG failed"
      verify_feature_log "$LOGS/ql-native.log" 0 0 0 0 0 0 3 || die "feature-check 6/6 fallback gamma metrics failed"
      verify_png_parity "$sdir/qlm_feat_gamma_inplace.png" "$sdir/qlm_feat_gamma_fallback.png" 0.01 || die "feature-check 6/6 in-place vs fallback PNG parity failed"
      rm -f "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"

      say "macOS Metal feature-check ($map / $factory) passed all 6 passes"
    else
      rm -rf "$QLN_OFFSCREEN_HOME/baseq3/qzconfig.cfg" "$QLN_OFFSCREEN_HOME/baseq3/repconfig.cfg"
      offscreen 60 "$basedir" "$QLN_OFFSCREEN_HOME" \
        +set r_vbo 1 +set r_enablePostProcess 1 +set r_enableBloom 1 +set r_flares 1 +set r_showtris 1 +set cg_shadows 2 \
        +devmap "$map" "$factory" +wait 25 +screenshot qlm_feat_tga +wait 2 +screenshotJPEG qlm_feat_jpg +wait 2 +screenshot levelshot +wait 4 +quit
      grep -qE 'renderermtl-null shutdown: .*blooms=[1-9][0-9]*.*flares=[1-9][0-9]*' "$LOGS/ql-native.log" ||
        die "mtl_null feature-check did not record QL bloom & flare calls: $LOGS/ql-native.log"
      say "headless Linux feature-check ($map / $factory) passed ($LOGS/ql-native.log)"
      grep -E 'renderermtl-null shutdown:' "$LOGS/ql-native.log" | tail -4 || true
    fi ;;
  restart-test)
    need_built
    acquire_lock
    DATA=$(data_dir)
    if [[ -n "$DATA" ]]; then
      basedir="$DATA"
    else
      basedir=$(prepare_probe_fixture)
      say "no pak00.pk3 found: using synthetic minimal fixture ($basedir)"
    fi
    local -a restart_args=(+set developer 1 +wait 2)
    local i
    for (( i = 1; i <= 20; i++ )); do
      restart_args+=(+vid_restart +wait 2)
    done
    restart_args+=(+quit)
    offscreen 180 "$basedir" "$QLN_OFFSCREEN_HOME" "${restart_args[@]}"
    local kept=$(grep -cF '...keeping the window' "$LOGS/ql-native.log" || true)
    (( kept == 20 )) || die "expected 20 window reuses across 20 restarts, got $kept: $LOGS/ql-native.log"
    if [[ "$UNAME_S" == Darwin ]]; then
      verify_restart_log "$LOGS/ql-native.log" 20 || die "20x vid_restart verification failed: $LOGS/ql-native.log"
    else
      local n_shut=$(grep -c 'renderermtl-null shutdown:' "$LOGS/ql-native.log" || true)
      (( n_shut >= 21 )) || die "expected >= 21 shutdowns in 20x vid_restart, got $n_shut: $LOGS/ql-native.log"
      say "20x vid_restart Linux null check passed ($n_shut shutdowns)"
    fi ;;
  timedemo)
    need_built; need_data
    acquire_lock
    shift
    local name=${1:-}
    [[ -n "$name" ]] || die "usage: ql-native.zsh timedemo <demo-name> [+args...]"
    shift
    QLM_STATS="${QLM_STATS:-500}" \
      offscreen 300 "$DATA" "$QLN_OFFSCREEN_HOME" +set timedemo 1 +set nextdemo quit "$@" +demo "$name"
    local result
    result=$(grep -E '[0-9]+ frames .* seconds .* fps' "$LOGS/ql-native.log" | tail -1 || true)
    [[ -n "$result" ]] || die "no timedemo result: $LOGS/ql-native.log"
    say "$name at ${QLN_SHOT_SIZE:-1280x720}, off-screen: $result"
    grep -E 'renderermtl: (stats|shutdown)' "$LOGS/ql-native.log" | tail -4 || true ;;
  parity)
    mac_only; need_built; need_data
    acquire_lock
    no_game
    local glmt_app="${2:-}"
    [[ -n "$glmt_app" ]] || die "usage: ql-native.zsh parity <glmt.app> (build a glmt reference from tag ql-native-glmt-working)"
    [[ -x "$glmt_app/Contents/MacOS/$QLN_EXE" ]] || die "glmt reference app not found at $glmt_app"
    [[ "${glmt_app:A}" != "${QLN_APP:A}" ]] || die "glmt reference app must not be the same bundle as $QLN_APP"
    local pdir="$QLN_OFFSCREEN_HOME/parity"
    local size="${QLN_SHOT_SIZE:-1280x720}"
    local w="${size%x*}" h="${size#*x}"
    local -a maps=(campgrounds bloodrun aerowalk longestyard toxicity)
    rm -rf "$pdir"
    mkdir -p "$pdir/mtl_home/baseq3" "$pdir/glmt_home/baseq3" "$pdir/logs"
    python3 - "$DATA/baseq3/pak00.pk3" "${maps[@]}" >"$pdir/spawns.txt" <<'PY'
import re, struct, sys, zipfile
zf = zipfile.ZipFile(sys.argv[1])
for m in sys.argv[2:]:
    bsp = zf.read(f"maps/{m}.bsp")
    off, ln = struct.unpack_from("<ii", bsp, 8)
    ents = bsp[off:off+ln].decode("latin1", errors="replace")
    pos = ("0", "0", "64", "0")
    for blk in re.findall(r"\{([^}]*)\}", ents):
        if '"info_player_deathmatch"' in blk:
            om = re.search(r'"origin"\s+"([^"]+)"', blk)
            am = re.search(r'"angle"\s+"([^"]+)"', blk)
            if om:
                xyz = om.group(1).split()
                z = str(int(float(xyz[2])) + 24)
                ang = am.group(1) if am else "0"
                pos = (xyz[0], xyz[1], z, ang)
                break
    print(m, *pos)
PY
    say "parity: 2D menu/console (${size}, r_enablePostProcess 0)"
    ( cd "$pdir/mtl_home" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy QLM_OFFSCREEN=1 QLM_PRESENT=tear \
        "$QLN_BIN/$QLN_EXE" +set fs_basepath "$DATA" +set fs_homepath "$pdir/mtl_home" \
        +set cl_renderer metal +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 \
        +set r_fullscreen 0 +set r_windowedMode -1 +set r_windowedWidth "$w" +set r_windowedHeight "$h" \
        +set r_enablePostProcess 0 +set con_speed 9999 +wait 20 +screenshotPNG mtl_menu +wait 4 +quit \
        </dev/null >"$pdir/logs/mtl_menu.log" 2>&1 )
    ( cd "$pdir/glmt_home" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy GLMT_SDL_OFFSCREEN=1 GLMT_PRESENT=tear \
        GLMT_LOG="$pdir/logs/glmt_menu_driver.log" \
        "$glmt_app/Contents/MacOS/$QLN_EXE" +set fs_basepath "$DATA" +set fs_homepath "$pdir/glmt_home" \
        +set cl_renderer opengl1 +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 \
        +set r_fullscreen 0 +set r_windowedMode -1 +set r_windowedWidth "$w" +set r_windowedHeight "$h" \
        +set r_enablePostProcess 0 +set con_speed 9999 +wait 20 +screenshotPNG glmt_menu +wait 4 +quit \
        </dev/null >"$pdir/logs/glmt_menu.log" 2>&1 )
    local map x y z ang
    while read -r map x y z ang; do
      no_game
      say "parity: $map (shot + recorded timedemo, spawn $x $y $z yaw $ang)"
      rm -f "$pdir/mtl_home/baseq3/qzconfig.cfg" "$pdir/mtl_home/baseq3/repconfig.cfg" \
            "$pdir/glmt_home/baseq3/qzconfig.cfg" "$pdir/glmt_home/baseq3/repconfig.cfg"
      printf 'setviewpos %s %s %s %s\n' "$x" "$y" "$z" "$ang" >"$pdir/mtl_home/baseq3/parity_pos.cfg"
      printf 'setviewpos %s %s %s %s\n' "$x" "$y" "$z" "$ang" >"$pdir/glmt_home/baseq3/parity_pos.cfg"
      ( cd "$pdir/mtl_home" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy QLM_OFFSCREEN=1 QLM_PRESENT=tear QLM_STATS=50 \
          "$QLN_BIN/$QLN_EXE" +set fs_basepath "$DATA" +set fs_homepath "$pdir/mtl_home" \
          +set cl_renderer metal +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 \
          +set r_fullscreen 0 +set r_windowedMode -1 +set r_windowedWidth "$w" +set r_windowedHeight "$h" \
          +set r_enablePostProcess 0 +set r_overBrightBits 0 +set r_vbo 1 +set cg_drawFPS 0 +set cg_drawTimer 0 +set con_notifytime 0 \
          +devmap "$map" ffa +wait 50 +team free +wait 20 +exec parity_pos.cfg +wait 40 +screenshotPNG "mtl_$map" \
          +set g_synchronousClients 1 +record "parity_$map" +wait 300 +stoprecord +wait 4 +quit \
          </dev/null >"$pdir/logs/mtl_$map.log" 2>&1 )
      ( cd "$pdir/glmt_home" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy GLMT_SDL_OFFSCREEN=1 GLMT_PRESENT=tear \
          GLMT_LOG="$pdir/logs/glmt_${map}_driver.log" \
          "$glmt_app/Contents/MacOS/$QLN_EXE" +set fs_basepath "$DATA" +set fs_homepath "$pdir/glmt_home" \
          +set cl_renderer opengl1 +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 \
          +set r_fullscreen 0 +set r_windowedMode -1 +set r_windowedWidth "$w" +set r_windowedHeight "$h" \
          +set r_enablePostProcess 0 +set r_overBrightBits 0 +set cg_drawFPS 0 +set cg_drawTimer 0 +set con_notifytime 0 \
          +devmap "$map" ffa +wait 50 +team free +wait 20 +exec parity_pos.cfg +wait 40 +screenshotPNG "glmt_$map" +wait 4 +quit \
          </dev/null >"$pdir/logs/glmt_$map.log" 2>&1 )
      mkdir -p "$pdir/glmt_home/baseq3/demos"
      cp -f "$pdir/mtl_home/baseq3/demos/parity_${map}".dm_*(N[1]) "$pdir/glmt_home/baseq3/demos/"
      ( cd "$pdir/mtl_home" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy QLM_OFFSCREEN=1 QLM_PRESENT=tear QLM_STATS=50 \
          "$QLN_BIN/$QLN_EXE" +set fs_basepath "$DATA" +set fs_homepath "$pdir/mtl_home" \
          +set cl_renderer metal +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 \
          +set r_fullscreen 0 +set r_windowedMode -1 +set r_windowedWidth "$w" +set r_windowedHeight "$h" \
          +set r_enablePostProcess 0 +set r_vbo 1 +set timedemo 1 +set nextdemo quit +demo "parity_$map" \
          </dev/null >"$pdir/logs/td_mtl_$map.log" 2>&1 )
      ( cd "$pdir/glmt_home" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy GLMT_SDL_OFFSCREEN=1 GLMT_PRESENT=tear \
          GLMT_LOG="$pdir/logs/td_glmt_${map}_driver.log" \
          "$glmt_app/Contents/MacOS/$QLN_EXE" +set fs_basepath "$DATA" +set fs_homepath "$pdir/glmt_home" \
          +set cl_renderer opengl1 +set com_maxfps "$QLN_FPS" +set r_swapInterval 0 \
          +set r_fullscreen 0 +set r_windowedMode -1 +set r_windowedWidth "$w" +set r_windowedHeight "$h" \
          +set r_enablePostProcess 0 +set timedemo 1 +set nextdemo quit +demo "parity_$map" \
          </dev/null >"$pdir/logs/td_glmt_$map.log" 2>&1 )
    done <"$pdir/spawns.txt"
    python3 - "$pdir" menu "${maps[@]}" <<'PY'
import math, os, re, struct, sys, zlib

def read_png(path):
    data = open(path, "rb").read()
    pos = 8; ihdr = None; idat = bytearray()
    while pos + 8 <= len(data):
        ln, ct = struct.unpack(">I4s", data[pos:pos+8])
        ch = data[pos+8:pos+8+ln]; pos += 12 + ln
        if ct == b"IHDR": ihdr = struct.unpack(">IIBBBBB", ch)
        elif ct == b"IDAT": idat.extend(ch)
        elif ct == b"IEND": break
    w, h, _, ct, _, _, _ = ihdr
    bpp = 3 if ct == 2 else 4
    raw = zlib.decompress(bytes(idat)); stride = w * bpp; prev = bytearray(stride); rgb = bytearray(w * h * 3)
    for y in range(h):
        off = y * (stride + 1); ft = raw[off]; row = bytearray(raw[off+1:off+1+stride])
        if ft == 1:
            for i in range(bpp, stride): row[i] = (row[i] + row[i-bpp]) & 0xff
        elif ft == 2:
            for i in range(stride): row[i] = (row[i] + prev[i]) & 0xff
        elif ft == 3:
            for i in range(stride):
                a = row[i-bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xff
        elif ft == 4:
            for i in range(stride):
                a = row[i-bpp] if i >= bpp else 0; b = prev[i]; c = prev[i-bpp] if i >= bpp else 0
                p = a + b - c; pa, pb, pc = abs(p-a), abs(p-b), abs(p-c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xff
        if bpp == 3: rgb[y*w*3:(y+1)*w*3] = row
        else:
            for x in range(w): rgb[(y*w+x)*3:(y*w+x)*3+3] = row[x*4:x*4+3]
        prev = row
    return w, h, rgb

pdir = sys.argv[1]
failed = False
for m in sys.argv[2:]:
    p1 = os.path.join(pdir, "mtl_home/baseq3/screenshots", f"mtl_{m}.png")
    p2 = os.path.join(pdir, "glmt_home/baseq3/screenshots", f"glmt_{m}.png")
    w1, h1, a = read_png(p1); w2, h2, b = read_png(p2)
    assert (w1, h1) == (w2, h2)
    sabs = ssq = sa = sb = sa2 = sb2 = sab = cnt = 0
    for i in range(0, len(a), 3):
        for c in range(3):
            x, y = a[i+c], b[i+c]; d = x - y
            sabs += abs(d); ssq += d * d; sa += x; sb += y; sa2 += x*x; sb2 += y*y; sab += x*y; cnt += 1
    mae = (sabs / cnt) / 255.0 * 100.0; mse = ssq / cnt
    psnr = 99.99 if mse == 0 else 10.0 * math.log10(255.0 * 255.0 / mse)
    ma, mb = sa / cnt, sb / cnt; cov = sab / cnt - ma * mb; va = sa2 / cnt - ma * ma; vb = sb2 / cnt - mb * mb
    corr = cov / math.sqrt(va * vb) if va > 0 and vb > 0 else 0.0
    log = open(os.path.join(pdir, "logs", f"mtl_{m}.log"), errors="replace").read()
    pso_ok = "pso_after_frame1=0" in log
    td_info = ""
    if m != "menu":
        tm = open(os.path.join(pdir, "logs", f"td_mtl_{m}.log"), errors="replace").read()
        tg = open(os.path.join(pdir, "logs", f"td_glmt_{m}.log"), errors="replace").read()
        rm = re.findall(r"[0-9]+ frames [0-9.]+ seconds [0-9.]+ fps", tm)
        rg = re.findall(r"[0-9]+ frames [0-9.]+ seconds [0-9.]+ fps", tg)
        gm = re.findall(r"gpu_avg=([0-9.]+)ms", tm)
        td_info = f" | td_mtl=[{rm[-1] if rm else 'MISSING'}, gpu_avg={gm[-1] if gm else '?'}ms] td_glmt=[{rg[-1] if rg else 'MISSING'}]"
        if not rm or not rg:
            failed = True
    print(f"{m:12s} {w1}x{h1} MAE={mae:5.2f}% PSNR={psnr:5.2f}dB corr={corr:.4f} pso_after1_zero={pso_ok}{td_info}")
    if not pso_ok or mae > 3.0 or corr < 0.95:
        failed = True
if failed:
    sys.exit("parity check failed threshold or missing timedemo")
PY
    say "5-map + menu parity & timedemo check passed ($pdir)" ;;
  logs)
    follow_logs ;;
  stop)
    pids=($(ps -axww -o pid=,command= 2>/dev/null | awk -v b="$QLN_BIN/$QLN_EXE" '{ pid = $1; $1 = ""; sub(/^ +/, ""); if (index($0, b) == 1) print pid }' || true))
    (( $#pids )) && { kill $pids 2>/dev/null || true; say "ioquakelive is asked to end"; } || say "ioquakelive does not run" ;;
  status)
    built && say "ioquakezero: $(cat "$QLN_APP_RES/VERSION" 2>/dev/null || print built)" || say "ioquakezero: not built (scripts/ql-native.zsh build)"
    d=$(data_dir)
    if [[ -n "$d" ]]; then
      extras=()
      [[ ! -f "$d/baseq3/bin.pk3" ]] || extras+=(bin.pk3)
      [[ ! -f "$d/web.pak" ]] || extras+=(web.pak)
      say "data: $d/baseq3/pak00.pk3$( (( $#extras )) && print -r -- " (+ ${(j:, :)extras})" )$( [[ -n "$(conf_get source)" ]] && print -r -- ", chosen: $(conf_get source)" || print -r -- " (first found)" )"
    else
      say "data: none (scripts/ql-native.zsh source; use depot | use steam | use folder <dir>)"
    fi
    say "home: $QLN_HOME"
    say "steam_app: $(steam_app_state)"
    ioql_running && say "ioquakelive: running" || say "ioquakelive: not running"
    data_status ;;
  *)
    die "usage: ql-native.zsh verify [--scope auto|full|areas] [--base ref] [--dry-run] | fetch | build | bundle [--fast] | install | bundle-conf | bundle-window <bundle> | play | debug | shot | timedemo <demo> | parity <glmt.app> | feature-check | restart-test | status | logs | stop | source | use depot|steam|folder <dir>|none | check folder <dir> | apply-defaults | import-config [dir] | prefs [get [key] | set key=val ...] | collect-logs [dest_dir]" ;;
esac
