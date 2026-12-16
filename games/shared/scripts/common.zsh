# Shared paths and shell helpers for native onmac.io game scripts. Sourced, not run.
#
# Callers set ROOT (their game folder, or Contents/Resources inside a built .app bundle) before
# sourcing this file; when unset, ROOT falls back to the directory above this script.
SHARED="${SHARED:-${${(%):-%x}:A:h:h}}"
ROOT="${ROOT:-${${(%):-%x}:A:h:h}}"
WORK="${QL_WORK:-$ROOT/work}"
DOWNLOADS="${QL_DOWNLOADS:-$WORK/downloads}"
LOGS="${QL_LOGS:-$WORK/logs}"

# Optional legacy import path defaults (read-only migration probes, never executed)
BOTTLE="${BOTTLE:-$WORK/bottle}"
STEAM_DIR="${STEAM_DIR:-$BOTTLE/drive_c/Program Files (x86)/Steam}"
QL_DIR="${QL_DIR:-$STEAM_DIR/steamapps/common/Quake Live}"
QL_APPID="${QL_APPID:-282440}"
QL_FPS="${QL_FPS:-250}"

say() { print -r -- "[onmac] $*"; }
die() { print -r -- "[onmac] $*" >&2; exit 1; }
sha256_of() { { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi; } 2>/dev/null | cut -d' ' -f1; }
mac_only() { [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this runs on an Apple Silicon Mac, not on $(uname -s) $(uname -m)"; }
