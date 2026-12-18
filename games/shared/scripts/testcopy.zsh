testcopy() {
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
  ( dir="$TESTCOPY_DIR" script=$$ zsh -c 'while kill -0 $script 2>/dev/null; do sleep 1; done; rm -rf "$dir"' </dev/null >/dev/null 2>&1 & )
}
testcopy_remove() { [[ -z "${TESTCOPY_DIR:-}" ]] || rm -rf "$TESTCOPY_DIR"; }
waited() { "$@" & wait $!; }
