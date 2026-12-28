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
[[ ! -f "$repo/LICENSE" ]] || cp "$repo/LICENSE" "$build/Resources/Licenses/Q2PRO-GPL-2.0.txt"
[[ ! -f "$repo/assets/q2-hud/fonts/OFL.txt" ]] || cp "$repo/assets/q2-hud/fonts/OFL.txt" "$build/Resources/Licenses/NotoSansMono-OFL.txt"
for f in ChakraPetch RussoOne Rajdhani; do
  [[ ! -f "$repo/assets/q2-hud/fonts/${f}-OFL.txt" ]] || cp "$repo/assets/q2-hud/fonts/${f}-OFL.txt" "$build/Resources/Licenses/${f}-OFL.txt"
done

bg="$here/Resources/Art/q2-background.jpg"
logo="$here/Resources/Art/q2-logo.png"
[[ -f "$bg" && -f "$logo" ]] || {
  print -u2 "missing Q2 launcher artwork in $here/Resources/Art (expected q2-background.jpg and q2-logo.png)"
  exit 1
}
cp "$bg" "$logo" "$build/Resources/Art/"
art_status="q2 art"

if [[ -n "${Q2N_SPARKLE:-}" ]]; then
  sparkle="$Q2N_SPARKLE"
elif [[ -n "${FIRSTSTART_SPARKLE:-}" ]]; then
  sparkle="$FIRSTSTART_SPARKLE"
elif [[ -f "$shared/scripts/sparkle.zsh" ]]; then
  source "$shared/scripts/sparkle.zsh"
  sparkle=$(sparkle_dir "$shared/.cache")
else
  sparkle="$shared/.cache/sparkle-2.10.0"
fi
[[ -d "$sparkle/Sparkle.framework" ]] || {
  print -u2 "no Sparkle.framework in $sparkle: set Q2N_SPARKLE=<unpacked archive>"
  exit 1
}
[[ ! -f "$sparkle/LICENSE" ]] || cp "$sparkle/LICENSE" "$build/Resources/Licenses/Sparkle-LICENSE.txt"

rm -rf "$build/Frameworks"
mkdir -p "$build/Frameworks"
ditto "$sparkle/Sparkle.framework" "$build/Frameworks/Sparkle.framework"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

swift_flags=(
  -parse-as-library
  -O
  -target arm64-apple-macos15.0
  -strict-concurrency=complete
  -file-prefix-map "${repo:h}/"=
  -debug-prefix-map "${repo:h}/"=
)
if [[ "${Q2N_SWIFT6:-1}" != 0 ]]; then
  swift_flags+=(-swift-version 6 -warnings-as-errors)
fi

kit_sources=(
  "$shared/kit/Sources/Backend.swift"
  "$shared/kit/Sources/Controls.swift"
  "$shared/kit/Sources/Rows.swift"
  "$shared/kit/Sources/Theme.swift"
  "$shared/kit/Sources/Tokens.swift"
  "$shared/kit/Sources/Window.swift"
  "$shared/kit/Sources/QuakeProfiles.swift"
  "$shared"/kit/Sources/Launcher{Steam,Updates}.swift
)
while IFS= read -r src; do
  [[ -n "$src" ]] && kit_sources+=("$shared/kit/Sources/$src")
done < "$shared/kit/launcher-sources.list"

sources=(
  "${kit_sources[@]}"
  "$here/Q2NativeUpdates.swift"
  "$here/Q2NativeOnboardingModel.swift"
  "$here/Q2NativeOnboardingViews.swift"
  "$here/Q2NativeMain.swift"
)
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
  build_log="$build/swiftc.log"
  swiftc -j "$jobs" "${swift_flags[@]}" \
    -import-objc-header "$shared/applauncher/applauncher_handover.h" \
    -F "$sparkle" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    -o "$build/FirstStart" \
    "${sources[@]}" >"$build_log" 2>&1 || {
      cat "$build_log" >&2
      exit 1
    }
  [[ ! -s "$build_log" ]] || cat "$build_log" >&2
  if grep -E '(^|/)Q2Native[A-Za-z]+\.swift:[0-9]+:[0-9]+: warning:' "$build_log" >/dev/null 2>&1; then
    print -u2 "build failed: Swift warnings found in app/"
    exit 1
  fi

  strip -x "$build/FirstStart"
  print "built $build/FirstStart ($art_status)"
  print -r -- "$stamp" >"$build/.stamp"
fi

if [[ "${1:-}" == --render ]]; then
  out="${2:-$repo/work/q2-metal/firststart-renders}"
  mkdir -p "$out"
  QUAKE_KIT_RESOURCES="$build/Resources" "$build/FirstStart" --render "${out:A}"
fi
