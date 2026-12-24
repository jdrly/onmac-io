#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
repo="${here:h:h:h}"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this draws with AppKit: run it on a Mac"; exit 1; }
out="${1:-$repo/work/kit-renders}"
build="$here/.build"
mkdir -p "$build" "$out"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
resources="${ONMAC_KIT_RESOURCES:-${QUAKE_KIT_RESOURCES:-$here/Resources}}"

swiftc -j 4 -parse-as-library -O -target arm64-apple-macos15.0 \
  -o "$build/kit-gallery" \
  "$here"/Sources/*.swift "$here/tools/GalleryMain.swift"
ONMAC_KIT_RESOURCES="$resources" "$build/kit-gallery" "${out:A}"

launcher_sources=()
for list in standalone-base-sources.list launcher-sources.list; do
  while IFS= read -r src; do
    launcher_sources+=("$here/Sources/$src")
  done < "$here/$list"
done

swiftc -j 4 -parse-as-library -typecheck -target arm64-apple-macos15.0 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  "${launcher_sources[@]}"

swiftc -j 4 -parse-as-library -O -target arm64-apple-macos15.0 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  -D LAUNCHER_PREVIEW \
  -o "$build/kit-shell-render" \
  "${launcher_sources[@]}" "$here/Sources/QuakeProfiles.swift" \
  "$here/tools/LauncherFixtures.swift" "$here/tools/ShellRenderMain.swift"
ONMAC_KIT_RESOURCES="$resources" "$build/kit-shell-render" --render "${out:A}" --profile "${KIT_RENDER_PROFILE:-all}"
