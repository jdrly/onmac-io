#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
export HOME=$box
unset APPLAUNCHER_PLAY
export APPLAUNCHER_EXECUTABLE=$box/alias
mkdir "$box"/{MacOS,Resources}
[[ $(uname) != Darwin ]] || export MACOSX_DEPLOYMENT_TARGET=15.0
cc -Wall -Wextra -Werror tests/game.c -o "$box/MacOS/game"
print -l 'window missing' 'gate missing' 'run game' > "$box/Resources/launcher.conf"
cc -Wall -Wextra -Werror applauncher.c -o "$box/MacOS/launch"
ln -s MacOS/launch "$APPLAUNCHER_EXECUTABLE"
cc -Wall -Wextra -Werror tests/session.c -o "$box/session"
"$box/session" "$box/MacOS/game"
if [[ $(uname) == Darwin ]]; then
  swiftc -j 4 -target arm64-apple-macos15.0 -parse-as-library -swift-version 6 -warnings-as-errors \
    -import-objc-header applauncher_session.h ../kit/Lifecycle/LauncherSession.swift \
    ../kit/tools/SessionTests.swift -o "$box/updates"
  "$box/updates" 30
fi
