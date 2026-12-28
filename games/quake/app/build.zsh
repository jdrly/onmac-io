#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this builds on a Mac"; exit 1; }
build="$here/.build"
rm -rf "$build/flavor" "$build/Resources"
mkdir -p "$build/Resources/Fonts" "$build/Resources/Art" "$build/Resources/Licenses"
cp "$shared"/kit/Resources/Fonts/*.ttf "$build/Resources/Fonts/"
[[ ! -f "$shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt" ]] || cp "$shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt" "$build/Resources/Licenses/BarlowCondensed-OFL.txt"
[[ ! -f "$shared/applauncher/LICENSE" ]] || cp "$shared/applauncher/LICENSE" "$build/Resources/Licenses/applauncher-LGPL-2.1.txt"
[[ ! -f "$repo/work/q1-metal/src/ezquake/LICENSE" ]] || cp "$repo/work/q1-metal/src/ezquake/LICENSE" "$build/Resources/Licenses/ezQuake-GPL-2.0.txt"
[[ ! -f "$repo/work/q1-metal/sdl2/src/LICENSE.txt" ]] || cp "$repo/work/q1-metal/sdl2/src/LICENSE.txt" "$build/Resources/Licenses/SDL2-zlib.txt"

bg="$here/Resources/Art/q1-background.jpg"
logo="$here/Resources/Art/q1-logo.png"
[[ -f "$bg" && -f "$logo" ]] || {
  print -u2 "missing Q1 launcher artwork in $here/Resources/Art (expected q1-background.jpg and q1-logo.png)"
  exit 1
}
cp "$bg" "$logo" "$build/Resources/Art/"
art_status="q1 art"

if [[ -n "${Q1N_SPARKLE:-}" ]]; then
  sparkle="$Q1N_SPARKLE"
elif [[ -n "${FIRSTSTART_SPARKLE:-}" ]]; then
  sparkle="$FIRSTSTART_SPARKLE"
elif [[ -f "$shared/scripts/sparkle.zsh" ]]; then
  source "$shared/scripts/sparkle.zsh"
  sparkle=$(sparkle_dir "$shared/.cache")
else
  sparkle="$shared/.cache/sparkle-2.10.0"
fi
[[ -d "$sparkle/Sparkle.framework" ]] || {
  print -u2 "no Sparkle.framework in $sparkle: set Q1N_SPARKLE=<unpacked archive>"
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
)
if [[ "${Q1N_SWIFT6:-0}" == 1 ]]; then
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

build_log="$build/swiftc.log"
swiftc "${swift_flags[@]}" -j "$(sysctl -n hw.ncpu)" \
  -import-objc-header "$shared/applauncher/applauncher_handover.h" \
  -F "$sparkle" -framework Sparkle \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  -o "$build/FirstStart" \
  "${kit_sources[@]}" \
  "$here/Q1Theme.swift" \
  "$here/Q1NativeUpdates.swift" \
  "$here/Q1NativeSinglePlayer.swift" \
  "$here/Q1NativeOnboardingModel.swift" \
  "$here/Q1NativeOnboardingViews.swift" \
  "$here/Q1NativeMain.swift" >"$build_log" 2>&1 || {
    cat "$build_log" >&2
    exit 1
  }
[[ ! -s "$build_log" ]] || cat "$build_log" >&2
if grep -E '(^|/)(Q1Theme|Q1Native[A-Za-z]+)\.swift:[0-9]+:[0-9]+: warning:' "$build_log" >/dev/null 2>&1; then
  print -u2 "build failed: Swift warnings found in app/"
  exit 1
fi

strip -x "$build/FirstStart"
print -r -- "${Q1N_SWIFT6:-0} $sparkle" >"$build/flavor"
print "built $build/FirstStart ($art_status)"

if [[ "${1:-}" == --render ]]; then
  out="${2:-$repo/work/q1-firststart-renders}"
  mkdir -p "$out"
  QUAKE_KIT_RESOURCES="$build/Resources" "$build/FirstStart" --render "${out:A}"
fi
