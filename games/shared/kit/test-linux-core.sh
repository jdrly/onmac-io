#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
swiftc=${SWIFTC:-swiftc}
cc=${CC:-$(dirname "$(command -v "$swiftc")")/clang}
flags=(-j 4 -parse-as-library -swift-version 6 -strict-concurrency=complete -warnings-as-errors)

"$swiftc" --version
echo BackendRunnerTests
"$swiftc" "${flags[@]}" Sources/Backend.swift tools/BackendRunnerTests.swift -o "$build/runner"
"$build/runner"
if "$build/runner" --negative >"$build/negative" 2>&1; then
  echo 'Expected the wrong exit code assertion to fail' >&2
  exit 1
fi
grep -qx 'FAIL exit code' "$build/negative"
echo 'PASS negative control'

echo ReleaseTests
"$swiftc" "${flags[@]}" Sources/{Backend,LauncherProfile,QuakeProfiles,LauncherReleaseClient,LauncherReleases}.swift \
  tools/ReleaseTests.swift -o "$build/releases"
"$build/releases" "$build/cache"

echo SessionTests
mkdir "$build"/{MacOS,Resources}
"$cc" -Wall -Wextra -Werror ../applauncher/tests/game.c -o "$build/MacOS/game"
"$cc" -Wall -Wextra -Werror ../applauncher/applauncher.c -o "$build/MacOS/launch"
printf '%s\n' 'window missing' 'gate missing' 'run game' > "$build/Resources/launcher.conf"
"$swiftc" "${flags[@]}" -import-objc-header ../applauncher/applauncher_session.h \
  Lifecycle/LauncherSession.swift tools/SessionTests.swift -o "$build/session"
HOME="$build" APPLAUNCHER_EXECUTABLE="$build/MacOS/launch" "$build/session" 30

echo AppPlaceTests
"$swiftc" "${flags[@]}" Sources/AppPlace.swift tools/AppPlaceTests.swift -o "$build/place"
"$build/place"
