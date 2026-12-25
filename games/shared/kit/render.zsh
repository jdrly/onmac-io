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
jobs=4 optimize=(-O)
[[ -z "${CI:-}" ]] || jobs=$(sysctl -n hw.ncpu) optimize=()

launcher_sources=()
for list in standalone-base-sources.list launcher-sources.list; do
  while IFS= read -r src; do
    launcher_sources+=("$here/Sources/$src")
  done < "$here/$list"
done

gallery() {
  swiftc -j "$jobs" -parse-as-library "${optimize[@]}" -target arm64-apple-macos15.0 \
    -o "$build/kit-gallery" \
    "$here"/Sources/*.swift "$here/tools/GalleryMain.swift"
  ONMAC_KIT_RESOURCES="$resources" "$build/kit-gallery" "${out:A}"
}

typecheck() {
  swiftc -j "$jobs" -parse-as-library -typecheck -target arm64-apple-macos15.0 \
    -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
    "${launcher_sources[@]}"
}

shell() {
  swiftc -j "$jobs" -parse-as-library "${optimize[@]}" -target arm64-apple-macos15.0 \
    -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
    -D LAUNCHER_PREVIEW \
    -o "$build/kit-shell-render" \
    "${launcher_sources[@]}" "$here/Sources/QuakeProfiles.swift" \
    "$here/tools/LauncherFixtures.swift" "$here/tools/ShellRenderMain.swift"
  ONMAC_KIT_RESOURCES="$resources" "$build/kit-shell-render" --render "${out:A}" --profile "${KIT_RENDER_PROFILE:-all}"
}

pids=() failed=0
for target in gallery typecheck shell; do
  if [[ -n "${CI:-}" ]]; then
    $target &
    pids+=($!)
  else
    $target
  fi
done
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
exit $failed
