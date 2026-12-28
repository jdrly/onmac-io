REPO=jdrly/onmac-io
TAG_PREFIX=quakelive-v
APP_NAME="Quake Live Native"
BUNDLE_ID=cz.jandrly.quakeliveonmac
APP_VERSION=1.0.1
FEED_URL=https://quakelive.onmac.io/appcast.xml
MACOS_MIN=15.0
NEEDS_COMPONENTS=0
ENTITLEMENTS=scripts/release/quakelive-native.entitlements.plist
ENTITLEMENTS_APP=0
ENTITLEMENTS_MACHO=(Contents/MacOS/ioquakelive.arm64)

NOTES=release/release-notes/$APP_VERSION.md
LICENSES=(
  ioquakezero-GPL-2.0.txt
  SDL3-zlib.txt
  Sparkle-LICENSE.txt
  BarlowCondensed-OFL.txt
  applauncher-LGPL-2.1.txt
  launcher-kit-MIT.txt
)

release_build() {
  local app=$1 work=$2 feed=${3:-} key=${4:-}
  QL_WORK="$work" QLN_BUNDLE=app QLN_APP="$app" QLN_APP_VERSION="$APP_VERSION" \
    QLN_BUNDLE_ID="$BUNDLE_ID" QLN_BUNDLE_NAME="$APP_NAME" \
    QLN_FEED_URL="$feed" QLN_ED_PUBLIC_KEY="$key" \
    "$ROOT/scripts/ql-native.zsh" build
}

release_commit() { sed -n 's/^commit //p' "$1/Contents/Resources/VERSION"; }

release_macho() {
  local app=$1 f
  for f in "$app"/Contents/MacOS/libSDL3*.dylib(N.) \
           "$app/Contents/MacOS/metalarm64.dylib" \
           "$app/Contents/MacOS/ioquakelive.arm64" \
           "$app/Contents/MacOS/FirstStart"; do
    print -r -- "${f#$app/}"
  done
}

release_check() {
  local app=$1 f conf="$1/Contents/Resources/launcher.conf"
  for f in MacOS/launch MacOS/ioquakelive.arm64 MacOS/metalarm64.dylib MacOS/FirstStart \
           Resources/renderermtl.metallib Resources/Assets.car Resources/AppIcon.icns \
           Resources/baseq3/qzbin.pk3 Resources/baseq3/pak01.pk3 Resources/VERSION \
           Resources/launcher.conf Resources/first-start.conf \
           Resources/scripts/ql-native.zsh Resources/scripts/common.zsh \
           Resources/Art/ql-background.jpg Resources/Art/ql-logo.png; do
    [[ -s "$app/Contents/$f" ]] || print -r -- "the bundle has no Contents/$f"
  done
  local -a art_files=("$app"/Contents/Resources/Art/*(N.:t))
  [[ "${(j:,:)${(@o)art_files}}" == "ql-background.jpg,ql-logo.png" ]] || print -r -- "the bundle's Contents/Resources/Art has unexpected files: ${art_files[*]:-none}"
  local -a sdls=("$app"/Contents/MacOS/libSDL3*.dylib(N.))
  (( $#sdls >= 1 )) && [[ -s "$sdls[1]" ]] || print -r -- "the bundle has no Contents/MacOS/libSDL3*.dylib"
  local -a stale=("$app"/Contents/MacOS/*libglmt*(N) "$app"/Contents/MacOS/*opengl*(N) \
                  "$app"/Contents/MacOS/*vulkan*(N) "$app"/Contents/MacOS/*MoltenVK*(N) \
                  "$app"/Contents/Frameworks/*libglmt*(N) "$app"/Contents/Frameworks/*opengl*(N) \
                  "$app"/Contents/Frameworks/*vulkan*(N) "$app"/Contents/Frameworks/*MoltenVK*(N))
  (( $#stale == 0 )) || print -r -- "the bundle carries forbidden glmt/opengl/vulkan binaries: ${stale#$app/}"
  grep -q -x 'run ioquakelive.arm64' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not run ioquakelive.arm64"
  grep -q -x 'window FirstStart' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no first-start window"
  grep -q -x 'env APPLAUNCHER_WINDOW=1' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not enter FirstStart"
  ! grep -q '^gate ' "$conf" 2>/dev/null || print -r -- "its launcher.conf still gates FirstStart"
  ! grep -q '^env QLM_STATS=' "$conf" 2>/dev/null || print -r -- "its launcher.conf sets QLM_STATS"
  ! grep -q '^env QLM_DEBUG=' "$conf" 2>/dev/null || print -r -- "its launcher.conf sets QLM_DEBUG"
  grep -q -x 'args-env QLN_LAUNCH_ARGS' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no args-env QLN_LAUNCH_ARGS"
  ! grep -q -x 'arg com_maxfps' "$conf" 2>/dev/null || print -r -- "its launcher.conf hardcodes com_maxfps"
  grep -q -x 'game=quakelive' "$app/Contents/Resources/first-start.conf" 2>/dev/null || print -r -- "its first-start.conf is not for quakelive"
  grep -q -x 'script=scripts/ql-native.zsh' "$app/Contents/Resources/first-start.conf" 2>/dev/null || print -r -- "its first-start.conf does not name scripts/ql-native.zsh"
  ! grep -q -E 'GLMT_|opengl1|libglmt' "$conf" 2>/dev/null || print -r -- "its launcher.conf references glmt or opengl1"
  ! grep -q -E '(^|[=| ])/(Users|private|tmp|var)/' "$conf" 2>/dev/null || print -r -- "its launcher.conf names a folder of the build machine"
  return 0
}

release_sign_extra() {
  emulate -L zsh
  setopt localtraps pipefail nounset
  local app=${1:-} identity=${2:-}
  [[ -n "$app" && -n "$identity" ]] || { print -u2 -r -- "release_sign_extra: missing app or signing identity"; return 1; }
  local pk3="$app/Contents/Resources/baseq3/qzbin.pk3"
  [[ -f "$pk3" ]] || { print -u2 -r -- "release_sign_extra: missing $pk3"; return 1; }
  pk3="${pk3:A}"

  local tmp staged d
  tmp=$(mktemp -d "${${TMPDIR:-/tmp}%/}/ql-qzbin.XXXXXX") || return 1
  tmp="${tmp:A}"
  staged=$(mktemp -d "${pk3:h}/.qzbin-stage.XXXXXX") || { rm -rf -- "$tmp"; return 1; }
  trap "rm -rf -- ${(q)tmp} ${(q)staged}" EXIT
  trap "rm -rf -- ${(q)tmp} ${(q)staged}; exit 130" INT
  trap "rm -rf -- ${(q)tmp} ${(q)staged}; exit 143" TERM

  unzip -q "$pk3" -d "$tmp" || return 1
  find "$tmp" \( -name '__MACOSX' -o -name '.DS_Store' \) -prune -exec rm -rf -- {} + || return 1

  local -a dylibs=("$tmp"/**/*.dylib(N.))
  (( $#dylibs > 0 )) || { print -u2 -r -- "release_sign_extra: no .dylib files found in $pk3"; return 1; }

  for d in "${dylibs[@]}"; do
    [[ -w "$d" ]] || chmod u+w "$d" || return 1
    strip -S "$d" || return 1
    codesign --force --timestamp --options runtime --sign "$identity" "$d" || return 1
  done

  ( cd "$tmp" && zip -q -X -r "$staged/qzbin.pk3" . ) || return 1
  chmod 0644 "$staged/qzbin.pk3" || return 1
  mv -f "$staged/qzbin.pk3" "$pk3" || return 1
}
