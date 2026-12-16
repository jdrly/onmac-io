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
app="${here:h:h}"
repo="${app:h}"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this builds on a Mac"; exit 1; }
build="$here/.build"
rm -rf "$build/Resources"
mkdir -p "$build/Resources/Fonts" "$build/Resources/Art"
cp "$app"/kit/Resources/Fonts/*.ttf "$build/Resources/Fonts/"
# a game's two pictures go together: both, or the game is left out
games=()
for g in q1 q2 ql; do
  hero="$repo/docs/design-assets/$g-steam-library-hero.jpg" logo="$repo/docs/design-assets/$g-steam-logo.png"
  if [[ -f "$hero" && -f "$logo" ]]; then
    cp "$hero" "$logo" "$build/Resources/Art/"
    games+=($g)
  elif [[ -f "$hero" || -f "$logo" ]]; then
    print -u2 "docs/design-assets has one of $g's two pictures and not the other"; exit 1
  fi
done
(( $#games )) || { print -u2 "no game's pictures in docs/design-assets (q1-steam-*, q2-steam-*, ql-steam-*): nothing to show in the window's header"; exit 1; }
# Sparkle, by its pin: the release scripts' helper where this tree has it, else what
# app/build.zsh unpacked (the same version)
if [[ -n "${FIRSTSTART_SPARKLE:-}" ]]; then sparkle="$FIRSTSTART_SPARKLE"
elif [[ -f "$repo/scripts/release/sparkle.zsh" ]]; then
  source "$repo/scripts/release/sparkle.zsh"
  sparkle=$(sparkle_dir "$app/.cache")
else sparkle="$app/.cache/sparkle-2.10.0"
fi
[[ -d "$sparkle/Sparkle.framework" ]] || { print -u2 "no Sparkle.framework in $sparkle: app/build.zsh fetches it by its pin, or FIRSTSTART_SPARKLE=<the unpacked archive> names it"; exit 1; }
rm -rf "$build/Frameworks"
mkdir -p "$build/Frameworks"
ditto "$sparkle/Sparkle.framework" "$build/Frameworks/Sparkle.framework"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# (the program looks for Sparkle in its bundle's Frameworks, and beside itself where it is
# run from this build folder: the renders, test-handover.zsh)
swiftc -parse-as-library -O -target arm64-apple-macos26.5 -import-objc-header "$repo/glmt/host/applauncher_handover.h" \
  -F "$sparkle" -framework Sparkle \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  -o "$build/FirstStart" "$app"/kit/Sources/*.swift "$here"/*.swift "$here/tools/FirstStartMain.swift" "$here/tools/FirstStartUpdates.swift"
# (no debug map in it: that names every object file by its path on this Mac)
strip -x "$build/FirstStart"
print "built $build/FirstStart (with the pictures of: $games)"
if [[ "${1:-}" == --render ]]; then
  out="${2:-$repo/work/firststart-renders}"
  mkdir -p "$out"
  QUAKE_KIT_RESOURCES="$build/Resources" "$build/FirstStart" --render "${out:A}"
fi
