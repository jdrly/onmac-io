# Sourced by the scripts that run a built app without a window (its renders, its drive in a
# sandbox). An app is never run under its own bundle id on a Mac, not even for a picture: what
# runs is a copy with a test id and name, in a scratch folder outside the repository and outside
# any folder of results, removed when the script ends.
#
#   source app/scripts/testcopy.zsh
#   trap 'testcopy_remove' EXIT                                   # in the calling script itself:
#   trap 'pkill -TERM -P $$ 2>/dev/null; exit 143' INT TERM HUP   # a function's EXIT is its own
#   testcopy "<app>" <test id> "<test name>"      sets TESTCOPY, the copy's path as the program
#                                                 in it will see its own
#   waited <command...>                           runs it in the background and waits, so that a
#                                                 signal to the script is acted on at once
#
# The copy goes when the script ends, however it ends. zsh does not run an EXIT trap (nor its
# exit hook, nor an always block) when the shell exits from inside a function, by `set -e` or by
# `exit` in a signal's trap, and that is where these scripts spend their time (`waited`). So the
# copy has a keeper of its own: a small process that waits for the script to be gone and then
# removes the folder. A run that was killed with its children cannot do even that, so a copy an
# earlier run left under the same test id is removed first.
testcopy() { # <app> <test id> <test name>
  local app=$1 id=$2 name=$3
  rm -rf "${TMPDIR:-/tmp}"/app-test-copy.$id.*(N)
  TESTCOPY_DIR=$(mktemp -d "${TMPDIR:-/tmp}/app-test-copy.$id.XXXXXX")
  TESTCOPY_DIR="${TESTCOPY_DIR:A}"
  TESTCOPY="$TESTCOPY_DIR/$name.app"
  ditto "$app" "$TESTCOPY"
  plutil -replace CFBundleIdentifier -string "$id" "$TESTCOPY/Contents/Info.plist"
  plutil -replace CFBundleName -string "$name" "$TESTCOPY/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "$name" "$TESTCOPY/Contents/Info.plist"
  codesign --force --sign - "$TESTCOPY" >/dev/null 2>&1
  codesign --verify --strict "$TESTCOPY"
  # the keeper: nothing of the script's pipes, so that whoever reads the script's output is not kept waiting
  ( dir="$TESTCOPY_DIR" script=$$ zsh -c 'while kill -0 $script 2>/dev/null; do sleep 1; done; rm -rf "$dir"' </dev/null >/dev/null 2>&1 & ) 
}
testcopy_remove() { [[ -z "${TESTCOPY_DIR:-}" ]] || rm -rf "$TESTCOPY_DIR"; }
waited() { "$@" & wait $!; }
