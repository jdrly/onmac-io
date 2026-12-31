GAME=quake2-native
REPO=jdrly/onmac-io
TAG_PREFIX=quake2-v
APP_NAME="Quake II Native"
BUNDLE_ID=cz.jandrly.quake2onmac
APP_VERSION=1.0.0
FEED_URL=https://quake2.onmac.io/appcast.xml
MACOS_MIN=15.0
NEEDS_COMPONENTS=0
ENTITLEMENTS_APP=0

HUD_FONT_FILES=(conchars.png {num,anum}_{0,1,2,3,4,5,6,7,8,9,minus}.png)
HUD_PICTURES=(
  ${^HUD_FONT_FILES} ch{1..18}.png ch{19..27}.svg marker.png
  i_{health,jacketarmor,combatarmor,bodyarmor,powerscreen,powershield}.png
  a_{shells,bullets,grenades,rockets,cells,slugs}.png
  w_{blaster,shotgun,sshotgun,machinegun,chaingun,glauncher,rlauncher,hyperblaster,railgun,bfg}.png
  p_{quad,invulnerability,silencer,rebreather,envirosuit}.png inventory.png
)
NOTES=release/release-notes/$APP_VERSION.md
LICENSES=(
  Q2PRO-GPL-2.0.txt
  SDL2-LICENSE.txt
  OpenAL-Soft-LGPL.txt
  zlib-ng-LICENSE.md
  libpng-LICENSE.txt
  applauncher-LGPL-2.1.txt
  Sparkle-LICENSE.txt
  BarlowCondensed-OFL.txt
  NotoSansMono-OFL.txt
  {ChakraPetch,RussoOne,Rajdhani}-OFL.txt
)

release_build() {
  local app=$1 work=$2 feed=${3:-} key=${4:-} sparkle
  sparkle=$(sparkle_dir "$SHARED/.cache") || return 1
  QL_WORK="$work" Q2M_WORK="$work/q2-metal" Q2M_BUNDLE=app Q2M_APP="$app" Q2M_APP_VERSION="$APP_VERSION" \
    Q2M_BUNDLE_ID="$BUNDLE_ID" Q2M_BUNDLE_NAME="$APP_NAME" \
    Q2M_SPARKLE="$sparkle" \
    Q2M_FEED_URL="$feed" Q2M_ED_PUBLIC_KEY="$key" \
    "$ROOT/scripts/q2-metal.zsh" build
}

release_commit() { sed -n 's/^commit //p' "$1/Contents/Resources/VERSION"; }

release_macho() {
  local app=$1 f
  for f in "$app"/Contents/MacOS/baseq2/*.dylib(N.) \
           "$app/Contents/MacOS/q2pro" \
           "$app/Contents/MacOS/FirstStart" "$app/Contents/Frameworks/libopenal.1.dylib"; do
    print -r -- "${f#$app/}"
  done
}

check_openal() {
  local lib=$1 deps
  [[ -s "$lib" && ! -L "$lib" && "$(lipo -archs "$lib")" == arm64 && "$(otool -D "$lib" | sed -n '2p')" == @rpath/libopenal.1.dylib ]] || return 1
  deps=$(otool -L "$lib") || return 1
  print -r -- "$deps" | awk '
    NR <= 2 { next }
    $1 ~ /^\/usr\/lib\/lib(System[.]B|c[+][+][.]1)[.]dylib$/ { next }
    $1 == "/System/Library/Frameworks/CoreAudio.framework/Versions/A/CoreAudio" { next }
    $1 == "/System/Library/Frameworks/AudioToolbox.framework/Versions/A/AudioToolbox" { next }
    $1 == "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation" { next }
    { print; exit 1 }
    END { if (NR < 3) exit 1 }'
}

release_check() {
  local app=$1 f conf="$1/Contents/Resources/launcher.conf"
  check_openal "$app/Contents/Frameworks/libopenal.1.dylib" || print -r -- "invalid or missing Contents/Frameworks/libopenal.1.dylib"
  for f in MacOS/launch MacOS/q2pro MacOS/FirstStart \
           Resources/q2pro.metallib Resources/q2pro.menu \
           Resources/hud/themes/{q4,cpma,tech}/${^HUD_FONT_FILES} \
           Resources/hud/sound/weapons/marker.wav \
           Resources/hud/pics/${^HUD_PICTURES} \
           Resources/Assets.car Resources/AppIcon.icns \
           Resources/VERSION Resources/launcher.conf Resources/first-start.conf \
           Resources/scripts/q2-metal.zsh Resources/scripts/common.zsh Resources/scripts/platform.zsh \
           Resources/Art/q2-background.jpg Resources/Art/q2-logo.png; do
    [[ -s "$app/Contents/$f" ]] || print -r -- "the bundle has no Contents/$f"
  done
  local -a art_files=("$app"/Contents/Resources/Art/*(N.:t))
  [[ "${(j:,:)${(@o)art_files}}" == "q2-background.jpg,q2-logo.png" ]] ||
    print -r -- "unexpected Contents/Resources/Art contents: ${art_files[*]:-none}"
  for f in $LICENSES; do
    [[ -s "$app/Contents/Resources/Licenses/$f" ]] || print -r -- "the bundle has no Contents/Resources/Licenses/$f"
  done
  otool -L "$app/Contents/MacOS/q2pro" 2>/dev/null | grep -E '^[[:space:]]+/usr/lib/libcurl[.]4[.]dylib[[:space:]]' >/dev/null ||
    print -r -- "q2pro does not link /usr/lib/libcurl.4.dylib"
  local -a game_libs=("$app"/Contents/MacOS/baseq2/game*.dylib(N.))
  (( $#game_libs >= 1 )) && [[ -s "$game_libs[1]" ]] || print -r -- "the bundle has no Contents/MacOS/baseq2/game*.dylib"
  local -a stale=("$app"/Contents/MacOS/*libglmt*(N) "$app"/Contents/MacOS/*opengl*(N) \
                  "$app"/Contents/MacOS/*libSDL*(N) "$app"/Contents/MacOS/*vulkan*(N) "$app"/Contents/MacOS/*MoltenVK*(N) \
                  "$app"/Contents/Frameworks/*libglmt*(N) "$app"/Contents/Frameworks/*opengl*(N) \
                  "$app"/Contents/Frameworks/*libSDL*(N) "$app"/Contents/Frameworks/*vulkan*(N) "$app"/Contents/Frameworks/*MoltenVK*(N))
  (( $#stale == 0 )) || print -r -- "the bundle carries forbidden glmt/opengl/vulkan/dynamic-SDL binaries: ${stale#$app/}"
  grep -q -x 'run q2pro' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not run q2pro"
  grep -q -x 'window FirstStart' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no first-start window"
  grep -q -x 'env APPLAUNCHER_WINDOW=1' "$conf" 2>/dev/null || print -r -- "its launcher.conf does not enter FirstStart"
  ! grep -q '^gate ' "$conf" 2>/dev/null || print -r -- "its launcher.conf still gates FirstStart"
  grep -q -x 'args-env Q2M_LAUNCH_ARGS' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no args-env Q2M_LAUNCH_ARGS"
  grep -q -x 'arg-unless Q2M_FPS_IN_ARGS r_maxfps' "$conf" 2>/dev/null || print -r -- "its launcher.conf has no arg-unless Q2M_FPS_IN_ARGS r_maxfps"
  ! grep -q -x 'arg r_maxfps' "$conf" 2>/dev/null || print -r -- "its launcher.conf hardcodes r_maxfps"
  grep -q -x 'game=quake2-native' "$app/Contents/Resources/first-start.conf" 2>/dev/null || print -r -- "its first-start.conf is not for quake2-native"
  grep -q -x 'script=scripts/q2-metal.zsh' "$app/Contents/Resources/first-start.conf" 2>/dev/null || print -r -- "its first-start.conf does not name scripts/q2-metal.zsh"
  ! grep -q -E 'GLMT_|opengl1|libglmt' "$conf" 2>/dev/null || print -r -- "its launcher.conf references glmt or opengl1"
  ! grep -q -E '(^|[=| ])/(Users|private|tmp|var)/' "$conf" 2>/dev/null || print -r -- "its launcher.conf names a folder of the build machine"
  return 0
}

release_verify_signed() {
  emulate -L zsh
  setopt pipefail nounset
  local app=${1:-}
  [[ -n "$app" && -d "$app" ]] || { print -u2 -r -- "release_verify_signed: missing app bundle"; return 1; }
  local game="$app/Contents/MacOS/q2pro"
  local launch="$app/Contents/MacOS/launch"
  local firststart="$app/Contents/MacOS/FirstStart"
  local audio="$app/Contents/Frameworks/libopenal.1.dylib"
  local -a targets=("$audio" "$game" "$launch" "$firststart" "$app"/Contents/MacOS/baseq2/game*.dylib(N.))
  local f
  for f in "$audio" "$game" "$launch" "$firststart"; do
    [[ -f "$f" ]] || { print -u2 -r -- "release_verify_signed: missing ${f#$app/}"; return 1; }
  done

  codesign --verify --deep --strict "$app" || { print -u2 -r -- "release_verify_signed: codesign --verify --deep --strict failed on $app"; return 1; }

  local ent_xml
  for f in "${targets[@]}"; do
    ent_xml=$(codesign -d --entitlements - --xml "$f" 2>/dev/null) ||
      { print -u2 -r -- "release_verify_signed: codesign -d failed on ${f#$app/}"; return 1; }
    if [[ -n "$ent_xml" ]]; then
      python3 -B - "$ent_xml" "${f#$app/}" <<'PY' || return 1
import plistlib, sys

raw = sys.argv[1].encode("utf-8")
rel = sys.argv[2]
start = raw.find(b"<?xml")
if start < 0:
    start = raw.find(b"<plist")
if start < 0:
    sys.exit(f"release_verify_signed: codesign returned no plist for {rel}")
data = plistlib.loads(raw[start:])
if data:
    sys.exit(f"release_verify_signed: {rel} must have zero entitlements, got: {data!r}")
PY
    fi
  done
}
