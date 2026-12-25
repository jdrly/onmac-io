#!/bin/zsh
set -uo pipefail
here="${0:A:h}"
bin="$here/.build/FirstStart"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this runs on a Mac"; exit 1; }
[[ -x "$bin" && -d "$here/.build/Frameworks/Sparkle.framework" ]] || { print -u2 "no FirstStart with Sparkle beside it: run build.zsh first"; exit 1; }
port="${1:-8763}"
id=cz.jandrly.quake4.updatetest.$$
box=$(mktemp -d /tmp/firststart-updates.XXXXXX)
server=""
cleanup() {
  [[ -z "$server" ]] || kill $server 2>/dev/null
  rm -rf "$box"
  defaults delete $id >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$id.plist"
  rm -rf "$HOME/Library/Caches/$id" "$HOME/Library/HTTPStorages/$id" "$HOME/Library/Saved Application State/$id.savedState"
}
trap cleanup EXIT
trap 'cleanup; exit 143' INT TERM HUP

checks=0 failures=0
ok() {
  local what="$1"; shift
  checks=$((checks + 1))
  if "$@" >/dev/null 2>&1; then print -r -- "ok    $what"; else failures=$((failures + 1)); print -r -- "FAIL  $what"; fi
}

bundle() {
  local app="$1/Test.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
  cp "$bin" "$app/Contents/MacOS/FirstStart"
  ditto "$here/.build/Frameworks/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
  {
    print -r -- '<?xml version="1.0" encoding="UTF-8"?>'
    print -r -- '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    print -r -- '<plist version="1.0"><dict>'
    print -r -- "<key>CFBundleIdentifier</key><string>$id</string>"
    print -r -- '<key>CFBundleName</key><string>FirstStart Update Test</string>'
    print -r -- '<key>CFBundleExecutable</key><string>FirstStart</string>'
    print -r -- '<key>CFBundlePackageType</key><string>APPL</string>'
    print -r -- '<key>CFBundleVersion</key><string>1.0</string>'
    print -r -- '<key>CFBundleShortVersionString</key><string>1.0</string>'
    print -r -- '<key>SUEnableAutomaticChecks</key><false/>'
    if [[ -n "$2" ]]; then
      print -r -- "<key>SUFeedURL</key><string>$2</string>"
      print -r -- '<key>SUPublicEDKey</key><string>yfxY4ORQfPcQWUMIenGgR0JIBYcL3+Osi3BP4KmPAH8=</string>'
    fi
    print -r -- '</dict></plist>'
  } >"$app/Contents/Info.plist"
  print -r -- "$app/Contents/MacOS/FirstStart"
}
feed() {
  mkdir -p "$box/feed"
  cat >"$box/feed/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><title>FirstStart update test</title>
<item><title>$1</title>
<sparkle:version>$1</sparkle:version><sparkle:shortVersionString>$1</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
<enclosure url="http://localhost:$port/nothing.zip" length="1" type="application/octet-stream" sparkle:edSignature="AAAA"/>
</item></channel></rss>
XML
}
said="" code=0 took=0
probe() {
  local t0=$EPOCHREALTIME
  if [[ -n "${2:-}" ]]; then said=$(QOM_UPDATE_AVAILABLE="$2" "$1" --check-updates 2>/dev/null); code=$?
  else said=$(env -u QOM_UPDATE_AVAILABLE "$1" --check-updates 2>/dev/null); code=$?; fi
  took=$(( EPOCHREALTIME - t0 ))
  print -r -- "      said \"$said\", ended with $code after ${took[1,4]} s"
}
zmodload zsh/datetime

feed 2.0
python3 -m http.server $port --bind localhost --directory "$box/feed" >/dev/null 2>&1 &
server=$!
for i in {1..40}; do curl -fs "http://localhost:$port/appcast.xml" >/dev/null 2>&1 && break; sleep 0.25; done
ok "the test's feed is served" curl -fs "http://localhost:$port/appcast.xml"

marker="$box/caches/updates/test.available"
with_feed=$(bundle "$box/with" "http://localhost:$port/appcast.xml")
without_feed=$(bundle "$box/without" "")

probe "$with_feed" "$marker"
ok "an update in the feed: said, and ended with 0" eval '[[ "$said" == "update 2.0" && $code == 0 ]]'
ok "the marker is there, in a folder that was made for it, with the version" eval '[[ "$(cat "$marker" 2>/dev/null)" == 2.0 ]]'
ok "well inside the launcher's 15 seconds" eval '(( took < 10 ))'

offer=$(QOM_UPDATE_AVAILABLE="$marker" "$with_feed" --drive update-offer)
ok "launcher reads the offered version without consuming the marker" eval '[[ "$offer" == 2.0 && "$(cat "$marker")" == 2.0 ]]'
offer=$(APPLAUNCHER_WINDOW_IF="$marker" QOM_UPDATE_AVAILABLE="$box/removed" "$with_feed" --drive update-offer)
ok "a consumed marker triggers a silent version check" test "$offer" = 2.0

probe "$with_feed" "$box/feed/appcast.xml/marker"
ok "an unwritable marker reports failure" eval '[[ $code == 1 && "$said" == "failed: update 2.0,"* ]]'

feed 1.0
offer=$(APPLAUNCHER_WINDOW_IF="$marker" QOM_UPDATE_AVAILABLE="$box/removed" "$with_feed" --drive update-offer)
ok "a silent check with no newer version dismisses the pending offer" test "$offer" = none
probe "$with_feed" "$marker"
ok "no update in the feed: said, and ended with 0" eval '[[ "$said" == none && $code == 0 ]]'
ok "the marker of before is taken away" eval '[[ ! -e "$marker" ]]'

print -r -- "kept" >"$marker"
kill $server 2>/dev/null; wait $server 2>/dev/null; server=""
probe "$with_feed" "$marker"
ok "a feed that cannot be asked: said so, and ended with 1" eval '[[ "$said" == failed:* && $code == 1 ]]'
ok "the marker is left as it was" eval '[[ "$(cat "$marker" 2>/dev/null)" == kept ]]'
ok "and still inside the limit" eval '(( took < 14 ))'

probe "$without_feed" "$marker"
ok "a bundle without a feed: nothing is asked, ended with 2" eval '[[ "$said" == "no feed:"* && $code == 2 && "$(cat "$marker")" == kept ]]'
probe "$with_feed"
ok "no marker from the launcher: nothing is asked, ended with 2" eval '[[ "$said" == "no marker:"* && $code == 2 ]]'

rm -f "$marker"
python3 -c 'import socket, sys
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("localhost", int(sys.argv[1])))
s.listen(8)
held = []
while True: held.append(s.accept())' $port >/dev/null 2>&1 &
server=$!
for i in {1..40}; do nc -z localhost $port >/dev/null 2>&1 && break; sleep 0.25; done
ok "a server that takes the connection and says nothing is there" nc -z localhost $port
ok "the limit is 12 seconds, before the launcher's 15" test "$(env -u QOM_UPDATE_TIMEOUT "$with_feed" --drive update-limit)" = 12
for value in "" 0 -1 13 1.5 soon; do
  ok "a limit of '$value' is refused" test "$(QOM_UPDATE_TIMEOUT="$value" "$with_feed" --drive update-limit)" = 12
done
export QOM_UPDATE_TIMEOUT=1
probe "$with_feed" "$marker"
unset QOM_UPDATE_TIMEOUT
ok "a feed that never answers: ended by its own limit" eval '[[ $code == 1 && "$said" == "failed: no answer from the feed in 1 seconds" ]] && (( took > 0.9 && took < 4 ))'
ok "and no marker" eval '[[ ! -e "$marker" ]]'
kill $server 2>/dev/null; server=""

left=$(ps -axww -o command= | grep -F "$box" | grep -v grep || true)
ok "no process of the test is left${left:+ ($left)}" eval '[[ -z "$left" ]]'
print -r -- "$((checks - failures)) passed, $failures failed"
(( failures == 0 ))
