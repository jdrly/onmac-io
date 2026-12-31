#!/bin/zsh

GAME=quake4-native
REPO=jdrly/onmac-io
TAG_PREFIX=quake4-v
APP_NAME="Quake 4 Native"
BUNDLE_ID=cz.jandrly.quake4native
APP_VERSION=1.1.0
FEED_URL=https://quake4.onmac.io/appcast.xml
MACOS_MIN=15.0
NEEDS_COMPONENTS=0
ENTITLEMENTS=scripts/release/quake4-native.entitlements.plist
ENTITLEMENTS_MACHO=()

Q4N_ROOT="${0:A:h:h:h}"
NOTES=release/release-notes/$APP_VERSION.md
LICENSES=(
  README.txt
  LICENSE
  LICENSING.md
  DOOM-3-ADDITIONAL-TERMS.txt
  DOOM-3-BFG-ADDITIONAL-TERMS.txt
  QUAKE-4-SDK-EULA.rtf
  openal-soft/COPYING
  openal-soft/LICENSE-pffft
  openal-soft/LICENSE-fmt
  openal-soft/LICENSE-gsl
  openal-soft/SOURCE.md
  openal-soft/openal-soft-1.25.2.tar.gz
  SDL3-zlib.txt
  RmlUi.txt
  JsonCpp.txt
  libtess2.txt
  zlib-ng.txt
  stb_vorbis.txt
  BarlowCondensed-OFL.txt
  applauncher-LGPL-2.1.txt
  launcher-kit-MIT.txt
  MD4.txt
  KHRONOS-GLES-MIT.txt
)

release_build() {
  local app=$1 work=$2 feed=${3:-} key=${4:-}
  QL_WORK="$work" "$ROOT/scripts/q4-metal.zsh" fetch || return 1
  QL_WORK="$work" "$ROOT/scripts/q4-metal.zsh" deps || return 1
  QL_WORK="$work" "$ROOT/scripts/q4-metal.zsh" build || return 1
  QL_WORK="$work" Q4M_BUNDLE=app Q4M_APP="$app" Q4M_APP_VERSION="$APP_VERSION" \
    Q4M_BUNDLE_ID="$BUNDLE_ID" Q4M_BUNDLE_NAME="$APP_NAME" \
    Q4M_FEED_URL="$feed" Q4M_ED_PUBLIC_KEY="$key" \
    "$ROOT/scripts/q4-metal.zsh" bundle
}

release_commit() { sed -n 's/^commit //p' "$1/Contents/Resources/VERSION"; }

Q4N_MACHOS=(
  Frameworks/libSDL3.0.dylib
  Frameworks/libopenal.1.dylib
  Frameworks/renderer-mtl_arm64.dylib
  Frameworks/game_arm64.dylib
  MacOS/openQ4-client_arm64
  MacOS/FirstStart
)

release_macho() {
  print -rl -- "${(@)Q4N_MACHOS/#/Contents/}"
}

_q4n_scan() {
  local problem=$1 pattern=$2
  shift 2
  if "$@" | LC_ALL=C grep -E "$pattern" >/dev/null; then
    print -r -- "$problem"
  elif (( pipestatus[1] != 0 || pipestatus[2] != 1 )); then
    print -r -- "failed to scan with $*"
  fi
}

_q4n_check_bundle_common() {
  local app=$1 dry=${2:-0} repo_root=${ROOT:-$Q4N_ROOT}
  local conf="$app/Contents/Resources/launcher.conf"
  local fsconf="$app/Contents/Resources/first-start.conf"
  local plist="$app/Contents/Info.plist"
  local lic_dir="$app/Contents/Resources/Licenses"
  local src_dir="$app/Contents/Resources/source"
  local f

  for f in Info.plist PkgInfo MacOS/launch \
           Resources/VERSION Resources/launcher.conf Resources/first-start.conf \
           Resources/scripts/q4-metal.zsh Resources/scripts/common.zsh \
           Resources/Art/q4-background.jpg Resources/Art/q4-logo.png \
           Resources/Fonts/BarlowCondensed-Bold.ttf; do
    [[ -s "$app/Contents/$f" ]] || print -r -- "the bundle has no Contents/$f"
  done

  if [[ -f "$plist" ]]; then
    python3 - "$plist" "$BUNDLE_ID" "$APP_NAME" "$MACOS_MIN" <<'PY' || true
import plistlib, sys
plist_path, want_id, want_name, want_min = sys.argv[1:5]
try:
    with open(plist_path, "rb") as fh:
        d = plistlib.load(fh)
except Exception as exc:
    print(f"Info.plist is invalid: {exc}")
    sys.exit(0)
checks = [
    ("CFBundleIdentifier", want_id),
    ("CFBundleName", want_name),
    ("CFBundleExecutable", "launch"),
    ("LSSupportsGameMode", True),
    ("LSApplicationCategoryType", "public.app-category.action-games"),
    ("NSHighResolutionCapable", True),
    ("NSDesktopFolderUsageDescription", "Collect Logs saves its zip file to your Desktop."),
    ("LSMinimumSystemVersion", want_min),
    ("OpenQ4RuntimeLayout", "self-contained-v1"),
    ("CFBundleIconFile", "AppIcon"),
    ("CFBundleIconName", "AppIcon"),
]
for k, want in checks:
    got = d.get(k)
    if got != want:
        print(f"Info.plist key {k} is {got!r}, expected {want!r}")
PY
  fi

  grep -q -x 'run openQ4-client_arm64' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not run openQ4-client_arm64"
  grep -q -x 'window FirstStart' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no first-start window"
  grep -q -x 'env APPLAUNCHER_WINDOW=1' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not enter FirstStart"
  ! grep -q '^gate ' "$conf" 2>/dev/null || print -r -- "its launcher.conf still gates FirstStart"
  grep -q -x 'args-env Q4M_LAUNCH_ARGS' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no args-env Q4M_LAUNCH_ARGS"
  ! grep -q 'Q4M_STATS' "$conf" 2>/dev/null || print -r -- "its launcher.conf sets Q4M_STATS"
  ! grep -q 'com_maxfps' "$conf" 2>/dev/null || print -r -- "its launcher.conf hardcodes com_maxfps"
  ! grep -q -E 'GLMT_|WINE|libglmt|opengl|MoltenVK|vulkan' "$conf" 2>/dev/null || print -r -- "its launcher.conf references forbidden GLMT/WINE/OpenGL/Vulkan tokens"
  ! grep -q -E '(^|[=| ])/(Users|home|private|tmp|var)/' "$conf" 2>/dev/null || print -r -- "its launcher.conf names a folder of the build machine"

  grep -q -x 'game=quake4' "$fsconf" 2>/dev/null || print -r -- "its first-start.conf is not for quake4"
  grep -q -x 'script=scripts/q4-metal.zsh' "$fsconf" 2>/dev/null || print -r -- "its first-start.conf does not name scripts/q4-metal.zsh"

  for f in "${LICENSES[@]}"; do
    [[ -s "$lic_dir/$f" ]] || print -r -- "the bundle is missing license collateral Licenses/$f"
  done
  if [[ -s "$lic_dir/LICENSE" ]]; then
    grep -q 'GNU GENERAL PUBLIC LICENSE' "$lic_dir/LICENSE" && grep -q 'Version 3' "$lic_dir/LICENSE" ||
      print -r -- "Licenses/LICENSE is not GPLv3"
  fi
  if [[ -s "$lic_dir/QUAKE-4-SDK-EULA.rtf" ]]; then
    grep -qi 'Quake 4' "$lic_dir/QUAKE-4-SDK-EULA.rtf" ||
      print -r -- "Licenses/QUAKE-4-SDK-EULA.rtf does not contain the Quake 4 SDK EULA"
  fi
  if [[ -s "$lic_dir/openal-soft/openal-soft-1.25.2.tar.gz" ]]; then
    gzip -t "$lic_dir/openal-soft/openal-soft-1.25.2.tar.gz" 2>/dev/null ||
      print -r -- "Licenses/openal-soft/openal-soft-1.25.2.tar.gz is not a valid gzip archive"
  fi
  if [[ -d "$app/Contents/Frameworks/Sparkle.framework" && ! -s "$lic_dir/Sparkle-LICENSE.txt" ]]; then
    print -r -- "the bundle carries Sparkle.framework without Licenses/Sparkle-LICENSE.txt"
  fi

  for f in OPENQ4_COMMIT README.txt \
           patches/openq4/0001-meson-renderer-mtl.patch \
           patches/openq4/0002-loader-metal-api.patch \
           patches/openq4/0003-window-metal-surface.patch \
           patches/openq4/0004-nongl-module-hooks.patch \
           patches/openq4/0005-qgl-types-only.patch \
           patches/openq4/0006-policy-tests-fork.patch \
           patches/openq4/0007-retained-4k-perf.patch \
           q4mtl/meson.build q4mtl/q4m_pipeline.mm \
           applauncher/applauncher.c applauncher/applauncher_handover.h \
           scripts/q4-metal.zsh scripts/release/quake4-native.zsh; do
    [[ -s "$src_dir/$f" ]] || print -r -- "the bundle is missing corresponding source Contents/Resources/source/$f"
  done

  local icon_doc="$repo_root/release/AppIcon.icon"
  if [[ -f "$icon_doc/icon.json" ]]; then
    python3 - "$icon_doc" <<'PY' || true
import json, os, sys, xml.etree.ElementTree as ET
doc = sys.argv[1]
try:
    data = json.load(open(os.path.join(doc, "icon.json"), encoding="utf-8"))
except Exception as exc:
    print(f"AppIcon.icon/icon.json invalid: {exc}")
    sys.exit(0)
if "macOS" not in ((data.get("supported-platforms") or {}).get("squares") or []):
    print("AppIcon.icon/icon.json missing macOS supported-platforms square")
groups = data.get("groups") or []
if not groups:
    print("AppIcon.icon/icon.json has no groups")
for g in groups:
    for layer in g.get("layers") or []:
        name = layer.get("image-name", "")
        path = os.path.join(doc, "Assets", name)
        if not os.path.isfile(path):
            print(f"AppIcon.icon missing asset Assets/{name}")
            continue
        try:
            ET.parse(path)
        except Exception as exc:
            print(f"AppIcon.icon asset Assets/{name} invalid XML: {exc}")
PY
  else
    print -r -- "missing Liquid Glass icon document $icon_doc/icon.json"
  fi

  local notes_path="$NOTES"
  [[ "$notes_path" == /* ]] || notes_path="$repo_root/$notes_path"
  if [[ ! -s "$notes_path" ]]; then
    print -r -- "missing release notes $NOTES"
  elif ! head -1 "$notes_path" | grep -q -F "$APP_VERSION"; then
    print -r -- "release notes $NOTES first line does not name $APP_VERSION"
  fi

  local bad_files
  bad_files="$(find "$app" \( -iname '*libglmt*' -o -iname '*opengl*' -o -iname '*moltenvk*' \
    -o -iname '*vulkan*' -o -iname 'pak00[1-9].pk4' -o -iname 'pak0[12][0-9].pk4' \
    -o -iname 'zpak_english.pk4' -o -iname '*.vfp' -o -iname '*.map' -o -iname '*.proc' \) 2>/dev/null || true)"
  [[ -z "$bad_files" ]] || print -r -- "the bundle contains forbidden or retail files: $bad_files"

  if (( ! dry )); then
    for f in "${Q4N_MACHOS[@]}" Resources/q4mtl.metallib Resources/Assets.car Resources/AppIcon.icns \
             Resources/baseoq4/mod.json \
             Resources/baseoq4/pak0.pk4 Resources/baseoq4/pak1.pk4 \
             Resources/baseoq4/pak2.pk4 Resources/baseoq4/pak3.pk4 \
             Resources/baseoq4/zpak_english_awakening.pk4 \
             Resources/baseoq4/pure-compat/pak0-0.15.0.pk4 \
             Resources/baseoq4/pure-compat/pak0-0.16.0-stock.pk4; do
      [[ -s "$app/Contents/$f" ]] || print -r -- "the bundle has no Contents/$f"
    done

    if [[ "$(uname -s)" == Darwin ]] && command -v otool >/dev/null 2>&1; then
      if ! plutil -lint -s "$plist" 2>/dev/null; then
        print -r -- "plutil -lint failed on $plist"
      fi
      local bin links dep
      for f in MacOS/launch "${Q4N_MACHOS[@]}"; do
        bin="$app/Contents/$f"
        [[ -f "$bin" ]] || continue
        if ! links=$(otool -L "$bin"); then
          print -r -- "failed to read dependencies of Contents/$f"
        elif grep -iE 'OpenGL\.framework|libGL\.|libOpenGL|libEGL|libGLES|libvulkan|MoltenVK|ANGLE|libglmt' <<<"$links" >/dev/null; then
          print -r -- "forbidden library dependency in Contents/$f"
        fi
        if [[ "$f" == MacOS/openQ4-client_arm64 ]]; then
          for dep in libopenal.1.dylib libSDL3.0.dylib; do
            [[ "$links" == *"@rpath/$dep"* ]] || print -r -- "openQ4-client_arm64 does not dynamically link @rpath/$dep"
          done
        fi
        [[ "$f" == MacOS/FirstStart || "$f" == MacOS/launch ]] && continue
        _q4n_scan "forbidden undefined GL/Vulkan/glmt symbol in Contents/$f" \
          '(^|[[:space:]])_(SDL_GL_|SDL_Vulkan_|CGL[A-Z]|NSOpenGL|gl[A-Z]|vk[A-Z]|glmt_)' nm -u "$bin"
        if [[ "$f" == MacOS/openQ4-client_arm64 || "$f" == Frameworks/renderer-mtl_arm64.dylib ]]; then
          _q4n_scan "runtime shader compilation token in Contents/$f" 'newLibraryWithSource|MTLCompileOptions' strings "$bin"
        fi
      done
    fi
  fi
  return 0
}

release_check() {
  local arg=${1:-} repo_root=${ROOT:-$Q4N_ROOT}
  if [[ "$arg" == "--dry" ]]; then
    local tmp issues
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/q4n-release-dry.XXXXXX")"
    trap "rm -rf -- ${(q)tmp}" EXIT INT TERM
    local dry_app="$tmp/$APP_NAME.app"
    Q4M_BUNDLE=app Q4M_APP="$dry_app" Q4M_APP_VERSION="$APP_VERSION" \
      Q4M_BUNDLE_ID="$BUNDLE_ID" Q4M_BUNDLE_NAME="$APP_NAME" \
      zsh "$repo_root/scripts/q4-metal.zsh" bundle-dry "$dry_app" >/dev/null || {
        print -r -- "bundle-dry failed to stage synthetic bundle"
        rm -rf -- "$tmp"
        trap - EXIT INT TERM
        return 1
      }
    issues="$(_q4n_check_bundle_common "$dry_app" 1)"
    rm -rf -- "$tmp"
    trap - EXIT INT TERM
    if [[ -n "$issues" ]]; then
      print -r -- "$issues"
      return 1
    fi
    return 0
  fi

  [[ -n "$arg" && -d "$arg" ]] || { print -r -- "usage: release_check <App.app | --dry>"; return 1; }
  _q4n_check_bundle_common "$arg" 0
}

if [[ "${ZSH_EVAL_CONTEXT:-}" == toplevel ]]; then
  set -euo pipefail
  cmd="${1:-}"
  shift 2>/dev/null || true
  case "$cmd" in
    release_check)
      if ! out="$(release_check "$@")" || [[ -n "$out" ]]; then
        print -u2 -r -- "[quake4-native] release_check FAILED:"
        print -u2 -r -- "$out"
        exit 1
      fi
      print -r -- "[quake4-native] release_check ok (${1:-bundle})"
      ;;
    release_macho)
      release_macho "$@"
      ;;
    release_commit)
      release_commit "$@"
      ;;
    *)
      print -u2 -r -- "usage: scripts/release/quake4-native.zsh {release_check [--dry | <App.app>] | release_macho <App.app> | release_commit <App.app>}"
      exit 2
      ;;
  esac
fi
