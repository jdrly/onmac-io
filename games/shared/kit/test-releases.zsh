#!/bin/zsh
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { print -u2 "Run the SwiftUI tests on a Mac"; exit 1; }
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if (( $# )); then set -- "${1:A}"; fi
cd "${0:A:h}"
zsh ../applauncher/test-session.zsh
zsh ../applauncher/test-recovery.zsh
zsh ../applauncher/test-profiles.zsh
python3 ../applauncher/tests/transfer.py
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
sources=(Sources/{Backend,Controls,Rows,Theme,Tokens,Window,QuakeProfiles}.swift)
while IFS= read -r src; do
  [[ -n "$src" ]] && sources+=("Sources/$src")
done < launcher-sources.list
jobs=4
[[ -z "${CI:-}" ]] || jobs=$(sysctl -n hw.ncpu)
swiftc -j "$jobs" -parse-as-library -target arm64-apple-macos15.0 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  -D LAUNCHER_PREVIEW -o "$build/test-releases" "${sources[@]}" tools/{LauncherFixtures,ReleaseTests}.swift
ONMAC_KIT_RESOURCES="$PWD/Resources" "$build/test-releases" "$build" "$@"
