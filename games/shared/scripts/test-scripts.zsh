#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
checks=0
ok() {
  local what=$1
  shift
  "$@" || { print -u2 -r -- "FAILED: $what"; exit 1; }
  (( ++checks ))
}

source "$here/common.zsh"
timed() {
  code=0
  wait_within "$1" "$2" || code=$?
}
sleep 0.1 & timed 5 $!
ok 'a command that ends in time keeps its success' [ "$code" = 0 ]
( exit 7 ) & timed 5 $!
ok 'a command that fails in time keeps its status' [ "$code" = 7 ]
sleep 30 & timed 1 $!
ok 'a command past the limit is ended with 124' [ "$code" = 124 ]
( kill() { builtin kill "$@"; [[ "$1" != -9 ]] || sleep 0.5; }
  sleep 30 & timed 1 $!
  [[ "$code" == 124 ]] ) || { print -u2 'FAILED: a timeout is reported as 124 when the watchdog is slow to exit'; exit 1; }
(( ++checks ))
( kill() { [[ "$1" == -9 ]] || builtin kill "$@"; }
  wait() { [[ "$1" != "$job" ]] || sleep 1.3; builtin wait "$@"; }
  sleep 0.1 & job=$!
  timed 1 $job
  [[ "$code" == 0 ]] ) || { print -u2 'FAILED: success is not reported as 124 when the watchdog fires late'; exit 1; }
(( ++checks ))
( zmodload() { return 1; }; zselect() { return 1; }
  sleep 0.3 & timed 3 $!
  [[ "$code" == 0 ]] ) || { print -u2 'FAILED: a missing zselect does not end the command at once'; exit 1; }
(( ++checks ))

source "$here/sparkle.zsh"
mkdir -p "$box/content/Sparkle.framework"
print -r -- licence >"$box/content/LICENSE"
tar -cJf "$box/good.tar.xz" -C "$box/content" .
SPARKLE_SHA256=$(sha256_of "$box/good.tar.xz")
curl() { [[ ! -e "$box/offline" ]] || return 6; print fetched >>"$box/curls"; sleep 0.2; cp "$box/good.tar.xz" "${@[(re)-o,-1][2]}"; }
cache="$box/cache" dir="$box/cache/sparkle-$SPARKLE_VERSION"
code=0
said=$(SPARKLE_ARCHIVE="$box/none/missing.tar.xz" sparkle_dir "$cache" 2>&1) || code=$?
ok 'a named archive that is missing is refused by name' eval '[[ $code == 1 && "$said" == *"SPARKLE_ARCHIVE is not a file"* ]]'
ok 'and is not downloaded' [ ! -e "$box/curls" ]
pids=()
for i in 1 2 3 4; do sparkle_dir "$cache" >"$box/out$i" 2>/dev/null & pids+=($!); done
for pid in $pids; do ok 'builds sharing a cache all succeed' wait "$pid"; done
for i in 1 2 3 4; do ok 'each gets the cached directory' eval '[[ "$(<"$box/out$i")" == "$dir" ]]'; done
expected=$(print -l .sparkle.lock "Sparkle-$SPARKLE_VERSION.tar.xz" "sparkle-$SPARKLE_VERSION")
listing=$(print -l "$cache"/*(DN:t) | LC_ALL=C sort)
[[ "$listing" == "$expected" ]] || print -u2 -r -- "the cache holds:"$'\n'"$listing"
ok 'the cache holds only the lock, the archive and its directory' [ "$listing" = "$expected" ]
ok 'the cached directory holds no nested copy' [ ! -e "$dir/unpacked" ]
touch "$box/offline"
rm "$dir/LICENSE"
touch "$dir/stale"
ok 'a cached directory without its licence is replaced from the archive' eval 'sparkle_dir "$cache" >/dev/null && [[ -s "$dir/LICENSE" && ! -e "$dir/stale" ]]'
rm "$dir/LICENSE"
( mv() { [[ "$2" != */broken ]] || sleep 1; command mv "$@"; }
  sparkle_dir "$cache" >/dev/null ) & slow=$!
sleep 0.3
sparkle_dir "$cache" >/dev/null
touch "$dir/in-use"
wait $slow
ok 'a slower build leaves the directory another build already uses' [ -e "$dir/in-use" ]
SPARKLE_SHA256=0
rm -r "$dir"
code=0
said=$(sparkle_dir "$cache" 2>&1) || code=$?
ok 'an archive that is not the pinned one is refused' eval '[[ $code == 1 && "$said" == *"is not the pinned one: $cache/"* && ! -e "$dir" ]]'
print -r -- "$checks shared script checks passed"
