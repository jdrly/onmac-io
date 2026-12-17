#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
sources=(Sources/{Backend,Controls,Rows,Theme,Tokens,Window}.swift)
while IFS= read -r src; do
  [[ -n "$src" ]] && sources+=("Sources/$src")
done < launcher-sources.list
swiftc -j 4 -parse-as-library -target arm64-apple-macos26.5 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  -D LAUNCHER_PREVIEW -o "$build/test-releases" "${sources[@]}" tools/{LauncherFixtures,ReleaseTests}.swift
QUAKE_KIT_RESOURCES="$PWD/Resources" "$build/test-releases" "$build" "$@"
