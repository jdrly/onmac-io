GAME=quake3-native
REPO=jdrly/onmac-io
TAG_PREFIX=quake3-v
APP_NAME="Quake III Native"
BUNDLE_ID=cz.jandrly.quake3onmac
APP_VERSION=1.0.1
FEED_URL=https://quake3.onmac.io/appcast.xml
MACOS_MIN=15.0
NEEDS_COMPONENTS=0
ENTITLEMENTS=scripts/release/quake3-native.entitlements.plist
ENTITLEMENTS_MACHO=(Contents/MacOS/quake3e.aarch64)
ENTITLEMENTS_APP=0

NOTES=release/release-notes/$APP_VERSION.md
LICENSES=(
  Quake3e-GPL-2.0.txt
  SDL3-zlib.txt
  Sparkle-LICENSE.txt
  BarlowCondensed-OFL.txt
  applauncher-LGPL-2.1.txt
  launcher-kit-MIT.txt
)

release_build() {
  local app=$1 work=$2 feed=${3:-} key=${4:-} sparkle
  sparkle=$(sparkle_dir "${work:h}/cache") || return 1
  QL_WORK="$work" "$ROOT/scripts/q3-native.zsh" fetch || return 1
  QL_WORK="$work" "$ROOT/scripts/q3-native.zsh" build || return 1
  QL_WORK="$work" Q3N_BUNDLE=app Q3N_APP="$app" Q3N_APP_VERSION="$APP_VERSION" \
    Q3N_BUNDLE_ID="$BUNDLE_ID" Q3N_BUNDLE_NAME="$APP_NAME" \
    Q3N_SPARKLE="$sparkle" \
    Q3N_FEED_URL="$feed" Q3N_ED_PUBLIC_KEY="$key" \
    "$ROOT/scripts/q3-native.zsh" bundle
}

release_commit() { sed -n 's/^commit //p' "$1/Contents/Resources/VERSION"; }

release_macho() {
  print -rl -- Contents/MacOS/quake3e.aarch64 Contents/MacOS/FirstStart
}

release_check() {
  local app=$1 f conf="$1/Contents/Resources/launcher.conf"
  for f in MacOS/launch MacOS/quake3e.aarch64 MacOS/FirstStart \
           Resources/q3mtl.metallib Resources/Assets.car Resources/AppIcon.icns \
           Resources/VERSION Resources/launcher.conf Resources/first-start.conf \
           Resources/scripts/q3-native.zsh Resources/scripts/common.zsh \
           Resources/Art/q3-background.jpg Resources/Art/q3-logo.png; do
    [[ -s "$app/Contents/$f" ]] || print -r -- "the bundle has no Contents/$f"
  done
  local -a art_files=("$app"/Contents/Resources/Art/*(N.:t))
  [[ "${(j:,:)${(o@)art_files}}" == "q3-background.jpg,q3-logo.png" ]] || print -r -- "unexpected Contents/Resources/Art contents: ${art_files[*]:-none}"
  local -a stale=("$app"/Contents/MacOS/*libglmt*(N) "$app"/Contents/MacOS/*opengl*(N) \
                  "$app"/Contents/MacOS/*libSDL*(N) "$app"/Contents/MacOS/*vulkan*(N) "$app"/Contents/MacOS/*MoltenVK*(N) \
                  "$app"/Contents/Frameworks/*libglmt*(N) "$app"/Contents/Frameworks/*opengl*(N) \
                  "$app"/Contents/Frameworks/*libSDL*(N) "$app"/Contents/Frameworks/*vulkan*(N) "$app"/Contents/Frameworks/*MoltenVK*(N))
  (( $#stale == 0 )) || print -r -- "the bundle carries forbidden glmt/opengl/vulkan/dynamic-SDL binaries: ${stale#$app/}"
  grep -q -x 'run quake3e.aarch64' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not run quake3e.aarch64"
  grep -q -x 'window FirstStart' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no first-start window"
  grep -q -x 'env APPLAUNCHER_WINDOW=1' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not enter FirstStart"
  ! grep -q '^gate ' "$conf" 2>/dev/null || print -r -- "its launcher.conf still gates FirstStart"
  ! grep -q '^env Q3M_STATS=' "$conf" 2>/dev/null || print -r -- "its launcher.conf sets Q3M_STATS"
  ! grep -q '^env Q3M_DEBUG=' "$conf" 2>/dev/null || print -r -- "its launcher.conf sets Q3M_DEBUG"
  grep -q -x 'args-env Q3N_LAUNCH_ARGS' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no args-env Q3N_LAUNCH_ARGS"
  grep -q -x 'game=quake3' "$app/Contents/Resources/first-start.conf" 2>/dev/null || print -r -- "its first-start.conf is not for quake3"
  grep -q -x 'script=scripts/q3-native.zsh' "$app/Contents/Resources/first-start.conf" 2>/dev/null || print -r -- "its first-start.conf does not name scripts/q3-native.zsh"
  ! grep -q -E 'GLMT_|opengl1|libglmt' "$conf" 2>/dev/null || print -r -- "its launcher.conf references glmt or opengl1"
  ! grep -q -E '(^|[=| ])/(Users|home|private|tmp|var)/' "$conf" "$app/Contents/Resources/first-start.conf" 2>/dev/null || print -r -- "its launcher.conf or first-start.conf names a folder of the build machine"
  return 0
}

release_verify_signed() {
  emulate -L zsh
  setopt pipefail nounset
  local app=${1:-}
  [[ -n "$app" && -d "$app" ]] || { print -u2 -r -- "release_verify_signed: missing app bundle"; return 1; }
  local game="$app/Contents/MacOS/quake3e.aarch64"
  local launch="$app/Contents/MacOS/launch"
  local firststart="$app/Contents/MacOS/FirstStart"
  local f
  for f in "$game" "$launch" "$firststart"; do
    [[ -f "$f" ]] || { print -u2 -r -- "release_verify_signed: missing ${f#$app/}"; return 1; }
  done

  codesign --verify --deep --strict "$app" || { print -u2 -r -- "release_verify_signed: codesign --verify --deep --strict failed on $app"; return 1; }

  local ent_xml
  ent_xml=$(codesign -d --entitlements - --xml "$game" 2>/dev/null || true)
  [[ -n "$ent_xml" ]] || { print -u2 -r -- "release_verify_signed: no entitlements found on Contents/MacOS/quake3e.aarch64"; return 1; }
  python3 -B - "$ent_xml" <<'PY' || return 1
import plistlib, sys

raw = sys.argv[1].encode("utf-8")
start = raw.find(b"<?xml")
if start < 0:
    start = raw.find(b"<plist")
if start < 0:
    sys.exit("release_verify_signed: could not locate XML plist in codesign output")
data = plistlib.loads(raw[start:])
if data != {"com.apple.security.cs.allow-jit": True}:
    sys.exit(f"release_verify_signed: quake3e.aarch64 entitlements must be ONLY com.apple.security.cs.allow-jit, got: {data!r}")
PY

  local other_ent
  for f in "$launch" "$firststart"; do
    other_ent=$(codesign -d --entitlements - --xml "$f" 2>/dev/null || true)
    if [[ -n "$other_ent" ]]; then
      python3 -B - "$other_ent" "${f#$app/}" <<'PY' || return 1
import plistlib, sys

raw = sys.argv[1].encode("utf-8")
rel = sys.argv[2]
start = raw.find(b"<?xml")
if start < 0:
    start = raw.find(b"<plist")
if start >= 0:
    data = plistlib.loads(raw[start:])
    if data:
        sys.exit(f"release_verify_signed: {rel} must have zero entitlements, got: {data!r}")
PY
    fi
  done
}
