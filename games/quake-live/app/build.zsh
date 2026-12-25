#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this builds on a Mac"; exit 1; }
build="$here/.build"
rm -rf "$build/Resources"
mkdir -p "$build/Resources/Fonts" "$build/Resources/Art" "$build/Resources/Licenses"
cp "$shared"/kit/Resources/Fonts/*.ttf "$build/Resources/Fonts/"
[[ ! -f "$shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt" ]] || cp "$shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt" "$build/Resources/Licenses/BarlowCondensed-OFL.txt"
[[ ! -f "$shared/applauncher/LICENSE" ]] || cp "$shared/applauncher/LICENSE" "$build/Resources/Licenses/applauncher-LGPL-2.1.txt"
[[ ! -f "$shared/kit/LICENSE" ]] || cp "$shared/kit/LICENSE" "$build/Resources/Licenses/launcher-kit-MIT.txt"
[[ ! -f "$repo/work/ql-native/src/ioquakezero/COPYING.txt" ]] || cp "$repo/work/ql-native/src/ioquakezero/COPYING.txt" "$build/Resources/Licenses/ioquakezero-GPL-2.0.txt"
[[ ! -f "$repo/work/ql-native/src/ioquakezero/code/SDL3/LICENSE.txt" ]] || cp "$repo/work/ql-native/src/ioquakezero/code/SDL3/LICENSE.txt" "$build/Resources/Licenses/SDL3-zlib.txt"

bg="$here/Resources/Art/ql-background.jpg"
logo="$here/Resources/Art/ql-logo.png"
[[ -f "$bg" && -f "$logo" ]] || {
  print -u2 "missing QL launcher artwork in $here/Resources/Art (expected ql-background.jpg and ql-logo.png)"
  exit 1
}
cp "$bg" "$logo" "$build/Resources/Art/"

if [[ -n "${FIRSTSTART_SPARKLE:-}" ]]; then sparkle="$FIRSTSTART_SPARKLE"
elif [[ -f "$shared/scripts/sparkle.zsh" ]]; then
  source "$shared/scripts/sparkle.zsh"
  sparkle=$(sparkle_dir "$shared/.cache")
else sparkle="$shared/.cache/sparkle-2.10.0"
fi
[[ -d "$sparkle/Sparkle.framework" ]] || { print -u2 "no Sparkle.framework in $sparkle: app/build.zsh fetches it by its pin, or FIRSTSTART_SPARKLE=<the unpacked archive> names it"; exit 1; }
[[ ! -f "$sparkle/LICENSE" ]] || cp "$sparkle/LICENSE" "$build/Resources/Licenses/Sparkle-LICENSE.txt"
rm -rf "$build/Frameworks"
mkdir -p "$build/Frameworks"
ditto "$sparkle/Sparkle.framework" "$build/Frameworks/Sparkle.framework"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

kit_sources=(
  "$shared/kit/Sources/AppPlace.swift"
  "$shared/kit/Sources/Backend.swift"
  "$shared/kit/Sources/Controls.swift"
  "$shared/kit/Sources/OldInstall.swift"
  "$shared/kit/Sources/PlatformGame.swift"
  "$shared/kit/Sources/Rows.swift"
  "$shared/kit/Sources/SteamGame.swift"
  "$shared/kit/Sources/Theme.swift"
  "$shared/kit/Sources/Tokens.swift"
  "$shared/kit/Sources/Window.swift"
  "$shared/kit/Sources/QuakeProfiles.swift"
)
while IFS= read -r src; do
  [[ -n "$src" ]] && kit_sources+=("$shared/kit/Sources/$src")
done < "$shared/kit/launcher-sources.list"

swift_flags=(-swift-version 6 -strict-concurrency=complete -warnings-as-errors -parse-as-library -O -target arm64-apple-macos15.0)
sources=("${kit_sources[@]}" "$here"/*.swift "$here/tools/FirstStartMain.swift" "$here/tools/FirstStartUpdates.swift")
inputs=("${sources[@]}" "$here/build.zsh" "$shared/applauncher/applauncher_handover.h" "$sparkle/Sparkle.framework/Resources/Info.plist")
stamp=$({
  print -rl -- "${swift_flags[@]}" "${SDKROOT:-}" "$DEVELOPER_DIR"
  swiftc --version 2>&1
  xcrun --sdk macosx --show-sdk-build-version
  shasum -a 256 "${inputs[@]}"
} | shasum -a 256)
if [[ -x "$build/FirstStart" && -f "$build/.stamp" && "$(<"$build/.stamp")" == "$stamp" ]]; then
  print "current $build/FirstStart"
else
  jobs=4
  [[ -z "${CI:-}" ]] || jobs=$(sysctl -n hw.ncpu)
  rm -f "$build/.stamp"
  swiftc -j "$jobs" "${swift_flags[@]}" -import-objc-header "$shared/applauncher/applauncher_handover.h" \
    -F "$sparkle" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    -o "$build/FirstStart" "${sources[@]}"
  strip -x "$build/FirstStart"
  print "built $build/FirstStart (ql art)"
  print -r -- "$stamp" >"$build/.stamp"
fi
if [[ "${1:-}" == --render ]]; then
  out="${2:-$repo/work/firststart-renders}"
  mkdir -p "$out"
  QUAKE_KIT_RESOURCES="$build/Resources" "$build/FirstStart" --render "${out:A}"
fi
