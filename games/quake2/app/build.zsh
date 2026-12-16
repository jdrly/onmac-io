#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this builds on a Mac"; exit 1; }
build="$here/.build"
rm -rf "$build/Resources"
mkdir -p "$build/Resources/Fonts" "$build/Resources/Art"
cp "$shared"/kit/Resources/Fonts/*.ttf "$build/Resources/Fonts/"

hero="$repo/docs/design-assets/q2-steam-library-hero.jpg"
logo="$repo/docs/design-assets/q2-steam-logo.png"
art_status="typographic header"
if [[ -f "$hero" && -f "$logo" ]]; then
  cp "$hero" "$logo" "$build/Resources/Art/"
  art_status="q2 art"
elif [[ -f "$hero" || -f "$logo" ]]; then
  print -u2 "docs/design-assets has one of q2's two pictures and not the other"
  exit 1
fi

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
  print -u2 "no Sparkle.framework in $sparkle: set Q2N_SPARKLE=<unpacked archive> or run scripts/release/sparkle.zsh"
  exit 1
}

rm -rf "$build/Frameworks"
mkdir -p "$build/Frameworks"
ditto "$sparkle/Sparkle.framework" "$build/Frameworks/Sparkle.framework"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

swift_flags=(
  -parse-as-library
  -O
  -target arm64-apple-macos26.5
  -strict-concurrency=complete
  -file-prefix-map "${repo:h}/"=
  -debug-prefix-map "${repo:h}/"=
)
if [[ "${Q2N_SWIFT6:-1}" != 0 ]]; then
  swift_flags+=(-swift-version 6 -warnings-as-errors)
fi

build_log="$build/swiftc.log"
swiftc "${swift_flags[@]}" \
  -import-objc-header "$shared/applauncher/applauncher_handover.h" \
  -F "$sparkle" -framework Sparkle \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  -o "$build/FirstStart" \
  "$shared/kit/Sources/Backend.swift" \
  "$shared/kit/Sources/Controls.swift" \
  "$shared/kit/Sources/Rows.swift" \
  "$shared/kit/Sources/Theme.swift" \
  "$shared/kit/Sources/Tokens.swift" \
  "$shared/kit/Sources/Window.swift" \
  "$here/Q2NativeUpdates.swift" \
  "$here/Q2NativeOnboardingModel.swift" \
  "$here/Q2NativeOnboardingViews.swift" \
  "$here/Q2NativeMain.swift" >"$build_log" 2>&1 || {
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

if [[ "${1:-}" == --render ]]; then
  out="${2:-$repo/work/q2-metal/firststart-renders}"
  mkdir -p "$out"
  QUAKE_KIT_RESOURCES="$build/Resources" "$build/FirstStart" --render "${out:A}"
fi
