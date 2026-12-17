#!/bin/zsh
# Compiles FirstStart, the first-start window of Quake and Quake II (on a Mac), and puts beside
# it what it needs in a game's bundle:
#   .build/FirstStart            goes to <game>.app/Contents/MacOS/FirstStart
#   .build/Frameworks/Sparkle.framework   what the program links for the app's updates
#                                (tools/FirstStartUpdates.swift): the bundle carries it in
#                                Contents/Frameworks, where the program looks first
#   .build/Resources/Fonts, Art  go to <game>.app/Contents/Resources/ (Art holds the pictures
#                                of every game this tree has them for; a bundle needs only its
#                                own two)
# A tree with one game's pictures (a game's own public repository) builds the same program; the
# renders then draw that game only. A tree with no game's pictures is refused.
# The bundle also needs Contents/Resources/first-start.conf (tools/FirstStartMain.swift says what
# is in it) and, in its launcher.conf, the line "window FirstStart" (glmt/host/README.md).
#
#   app/games/firststart/build.zsh                    the program
#   app/games/firststart/build.zsh --render [folder]  also every state of the window as PNGs,
#                                                     for each game whose pictures are here
#                                                     (default work/firststart-renders)
set -euo pipefail
here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this builds on a Mac"; exit 1; }
build="$here/.build"
rm -rf "$build/Resources"
mkdir -p "$build/Resources/Fonts" "$build/Resources/Art"
cp "$shared"/kit/Resources/Fonts/*.ttf "$build/Resources/Fonts/"
# Q4 library art (hero + logo must both exist)
games=()
hero="$repo/docs/design-assets/q4-steam-library-hero.jpg"
logo="$repo/docs/design-assets/q4-steam-logo.png"
if [[ -f "$hero" && -f "$logo" ]]; then
  cp "$hero" "$logo" "$build/Resources/Art/"
  games+=(q4)
else
  print -u2 "missing Q4 art in $repo/docs/design-assets (expected q4-steam-library-hero.jpg and q4-steam-logo.png)"; exit 1
fi
# Sparkle, by its pin
if [[ -n "${FIRSTSTART_SPARKLE:-}" ]]; then sparkle="$FIRSTSTART_SPARKLE"
elif [[ -f "$shared/scripts/sparkle.zsh" ]]; then
  source "$shared/scripts/sparkle.zsh"
  sparkle=$(sparkle_dir "$shared/.cache")
else sparkle="$shared/.cache/sparkle-2.10.0"
fi
[[ -d "$sparkle/Sparkle.framework" ]] || { print -u2 "no Sparkle.framework in $sparkle: set FIRSTSTART_SPARKLE or ensure shared/scripts/sparkle.zsh can fetch it"; exit 1; }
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
)
# (the program looks for Sparkle in its bundle's Frameworks, and beside itself where it is
# run from this build folder: the renders, test-handover.zsh)
swiftc -parse-as-library -O -target arm64-apple-macos26.5 -import-objc-header "$shared/applauncher/applauncher_handover.h" \
  -F "$sparkle" -framework Sparkle \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  -o "$build/FirstStart" "${kit_sources[@]}" "$here"/*.swift "$here/tools/FirstStartMain.swift" "$here/tools/FirstStartUpdates.swift"
# (no debug map in it: that names every object file by its path on this Mac)
strip -x "$build/FirstStart"
print "built $build/FirstStart (with the pictures of: $games)"
if [[ "${1:-}" == --render ]]; then
  out="${2:-$repo/work/firststart-renders}"
  mkdir -p "$out"
  QUAKE_KIT_RESOURCES="$build/Resources" "$build/FirstStart" --render "${out:A}"
fi
