SHARED="${SHARED:-${${(%):-%x}:A:h:h}}"
ROOT="${ROOT:-${${(%):-%x}:A:h:h}}"
WORK="${QL_WORK:-$ROOT/work}"
DOWNLOADS="${QL_DOWNLOADS:-$WORK/downloads}"
LOGS="${QL_LOGS:-$WORK/logs}"

BOTTLE="${BOTTLE:-$WORK/bottle}"
STEAM_DIR="${STEAM_DIR:-$BOTTLE/drive_c/Program Files (x86)/Steam}"
QL_DIR="${QL_DIR:-$STEAM_DIR/steamapps/common/Quake Live}"
QL_APPID="${QL_APPID:-282440}"
QL_FPS="${QL_FPS:-250}"

say() { print -r -- "[onmac] $*"; }
die() { print -r -- "[onmac] $*" >&2; exit 1; }
sha256_of() { { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi; } 2>/dev/null | cut -d' ' -f1; }
mac_only() { [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this runs on an Apple Silicon Mac, not on $(uname -s) $(uname -m)"; }

wait_within() {
  local limit=$1 pid=$2 watchdog rc=0
  ( if zmodload zsh/zselect; then zselect -t $((limit * 100)) || true; else sleep "$limit"; fi; trap "" TERM; kill -9 "$pid" ) </dev/null >/dev/null 2>&1 &
  watchdog=$!
  wait "$pid" || rc=$?
  kill "$watchdog" 2>/dev/null || true
  if wait "$watchdog" 2>/dev/null && (( rc == 137 )); then return 124; fi
  return $rc
}

prepare_macos_make_dir() {
  local dir=$1
  [[ -f "$dir/.macos-target" && "$(<"$dir/.macos-target")" == "$MACOSX_DEPLOYMENT_TARGET" ]] && return 0
  rm -rf "$dir"
  mkdir -p "$dir"
  print -r -- "$MACOSX_DEPLOYMENT_TARGET" >"$dir/.macos-target"
}

check_macos_target() {
  local contents="$1/Contents" minimum bin minos expected
  minimum=$(plutil -extract LSMinimumSystemVersion raw "$contents/Info.plist")
  [[ "$minimum" == "$MACOSX_DEPLOYMENT_TARGET" ]] || die "LSMinimumSystemVersion $minimum, expected $MACOSX_DEPLOYMENT_TARGET"
  for bin in "$contents"/MacOS/**/*(N.) "$contents"/Frameworks/*.dylib(N.); do
    expected=$minimum
    [[ "${bin:t}" != FirstStart ]] || expected=15.0
    minos=$(otool -l "$bin" | awk '$1 == "minos" {print $2}')
    [[ "$minos" == "$expected" ]] || die "${bin:t} minos $minos, expected $expected"
    say "${bin:t} minos $minos (LSMinimumSystemVersion $minimum)"
  done
}
