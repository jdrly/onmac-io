#!/bin/zsh
# Compiles the kit alone and draws its component sheet in every theme, as PNGs, without showing
# anything (on a Mac). The first thing to run after a change to the kit: it needs no app.
#
#   app/kit/render.zsh [folder]     default work/kit-renders
set -euo pipefail
here="${0:A:h}"
repo="${here:h:h:h}"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this draws with AppKit: run it on a Mac"; exit 1; }
out="${1:-$repo/work/kit-renders}"
build="$here/.build"
mkdir -p "$build" "$out"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
resources="${QUAKE_KIT_RESOURCES:-$here/Resources}"

swiftc -parse-as-library -O -target arm64-apple-macos26.5 \
  -o "$build/kit-gallery" \
  "$here"/Sources/*.swift "$here/tools/GalleryMain.swift"
QUAKE_KIT_RESOURCES="$resources" "$build/kit-gallery" "${out:A}"

launcher_sources=(
  "$here/Sources/Backend.swift"
  "$here/Sources/Controls.swift"
  "$here/Sources/Rows.swift"
  "$here/Sources/Theme.swift"
  "$here/Sources/Tokens.swift"
  "$here/Sources/Window.swift"
)
while IFS= read -r src; do
  [[ -n "$src" ]] || continue
  launcher_sources+=("$here/Sources/$src")
done < "$here/launcher-sources.list"

swiftc -parse-as-library -typecheck -target arm64-apple-macos26.5 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  "${launcher_sources[@]}"

swiftc -parse-as-library -O -target arm64-apple-macos26.5 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  -D LAUNCHER_PREVIEW \
  -o "$build/kit-shell-render" \
  "${launcher_sources[@]}" "$here/tools/LauncherFixtures.swift" "$here/tools/ShellRenderMain.swift"
QUAKE_KIT_RESOURCES="$resources" "$build/kit-shell-render" --render "${out:A}" --profile "${KIT_RENDER_PROFILE:-all}"
