#!/bin/zsh
set -euo pipefail
setopt extended_glob
cd "${0:A:h}"
box=$(mktemp -d)
box=${box:A}
trap 'rm -rf "$box"' EXIT
[[ $(uname) != Darwin ]] || export MACOSX_DEPLOYMENT_TARGET=15.0
app="$box/Two Games.app/Contents"
res=$app/Resources
mkdir -p "$app/MacOS" "$res" "$box/user" "$box/data one" "$box/data two"
cc -Wall -Wextra -Werror applauncher.c -o "$app/MacOS/launch"
cc -Wall -Wextra -Werror tests/handover.c -o "$app/MacOS/window"
cp "$app/MacOS/window" "$app/MacOS/engine one"
cp "$app/MacOS/window" "$app/MacOS/engine two"
print -r -- $'#!/bin/sh\necho "before $1 ${APPLAUNCHER_PROFILE-unset}" >>"$RECORD"' >"$app/MacOS/helper"
print -r -- $'#!/bin/sh\necho "daily ${APPLAUNCHER_PROFILE-unset}" >"$DAILY"' >"$app/MacOS/check"
chmod +x "$app/MacOS"/{helper,check}
touch "$box"/data\ {one,two}/pak

common=(
  'profile one'
  'profile two'
  "env ROOT=$box"
  'env COMMON=shared value'
  'env APPLAUNCHER_WINDOW=1'
  'window window'
  'window-if ${ROOT}/offer'
  'daily ${ROOT}/state/checked|check'
  'log ${ROOT}/logs/window.log'
)
one=(
  'run engine one'
  'env ENGINE=one'
  'env ONLY_ONE=1'
  'home ${ROOT}/home one'
  'log ${ROOT}/logs/one.log'
  'need ${ROOT}/data one/pak|No data for one.'
  'arg -one'
  'arg-alone +menu'
)
two=(
  'run engine two'
  'env ENGINE=two'
  'env ONLY_TWO=1'
  'home ${ROOT}/home two'
  'log ${ROOT}/logs/two.log'
  'need ${ROOT}/data two/pak|No data for two.'
  'before helper|two words'
  'arg -base'
  'arg-folder-with pak|${ROOT}/missing|${ROOT}/data two'
  'arg-unless FPS_IN_ARGS +fps 125'
  'args-env EXTRA'
  'arg-alone +menu'
)
restore() {
  print -rl -- "$common[@]" >"$res/launcher.conf"
  print -rl -- "$one[@]" >"$res/launcher-one.conf"
  print -rl -- "$two[@]" >"$res/launcher-two.conf"
}
launch() {
  local -a vars=()
  while [[ ${1:-} == [A-Z_]##=* ]]; do vars+=("$1"); shift; done
  rm -rf "$box"/{record,daily,out,logs} "$box"/home*(N)
  code=0
  env -i PATH="$PATH" HOME="$box/user" RECORD="$box/record" DAILY="$box/daily" APPLAUNCHER_NO_ALERT=1 \
    "$vars[@]" "$app/MacOS/launch" "$@" >"$box/out" 2>&1 || code=$?
}
checks=0
bad() { print -u2 -r -- "FAILED: $1"; [[ ! -e $box/record ]] || cat "$box/record" >&2; cat "$box/out" >&2; exit 1; }
ok() {
  local what=$1
  shift
  "$@" || bad "$what"
  (( ++checks ))
}
same() { [[ $1 == "$2" ]] || { print -u2 -r -- "expected:"$'\n'"$2"; return 1; } }
record() { [[ ! -e $box/record ]] || print -r -- "$(<"$box/record")"; }
refused() {
  local what=$1 says=$2
  ok "$what fails" [ "$code" = 1 ]
  ok "$what says why" grep -qF -- "$says" "$box/out" "$box"/logs/*(N)
  ok "$what starts no game" eval '[[ "$(record)" != *"start=engine"* ]]'
}
lines() { print -rl -- "$@"; }
window=(start=window)
seen=("HOME=$box/user" 'COMMON=shared value')
out_one=('start=engine one' "HOME=$box/home one" 'COMMON=shared value' ENGINE=one ONLY_ONE=1)
engine_one() { lines "$out_one[1]" 'arg=<-one>' "$@" "${(@)out_one[2,-1]}"; }
engine_two() { lines 'before two words unset' 'start=engine two' 'arg=<-base>' "arg=<$box/data two>" "$@" "HOME=$box/home two" 'COMMON=shared value' ENGINE=two ONLY_TWO=1; }

restore
launch PICK=two EXTRA='+map  start' '+name' 'two words' -psn_0_1
passed=('arg=<+name>' 'arg=<two words>')
ok 'selected profile succeeds' [ "$code" = 0 ]
ok 'window and the selected engine each start once with exact argv, HOME and env' same "$(record)" \
  "$(lines "$window[@]" "$passed[@]" "$seen[@]"; engine_two 'arg=<+fps 125>' 'arg=<+map>' 'arg=<start>' "$passed[@]")"
ok 'only the window and selected profile write logs' same "$(print -rl -- "$box"/logs/*(:t))" $'two.log\nwindow.log'
ok 'selected log has one launch' [ "$(grep -c '^=== ' "$box/logs/two.log")" = 1 ]
ok 'selected log has the exact command' eval '[[ "$(<"$box/logs/two.log")" == *"$app/MacOS/engine two -base $box/data two +fps 125 +map start +name two words"* ]]'
ok 'selected log has the engine output' grep -qx 'start=engine two' "$box/logs/two.log"
ok 'no other home is made' [ ! -e "$box/home one" ]

launch PICK=two FPS_IN_ARGS=1
ok 'inherited option drops its argument and arg-alone applies' same "$(record)" \
  "$(lines "$window[@]" "$seen[@]"; engine_two 'arg=<+menu>')"
launch PICK=one
ok 'the other profile is isolated' same "$(record)" "$(lines "$window[@]" "$seen[@]"; engine_one 'arg=<+menu>')"
launch PICK=one ENGINE=mine
out_mine=("${(@)out_one:#ENGINE=one}")
ok 'a user value still wins over a profile value' same "$(sed -n '/^start=engine/,$p' "$box/record")" \
  "$(lines "$out_mine[1]" 'arg=<-one>' 'arg=<+menu>' "${(@)out_mine[2,3]}" ENGINE=mine ONLY_ONE=1)"
launch
ok 'plain play starts the first profile' same "$(record)" "$(lines "$window[@]" "$seen[@]"; engine_one 'arg=<+menu>')"

launch APPLAUNCHER_PROFILE=two
ok 'inherited selector is ignored on a normal launch' same "$(record)" "$(lines "$window[@]" "$seen[@]"; engine_one 'arg=<+menu>')"
launch STALE=two
ok 'plain play clears a stale selector' same "$(record)" "$(lines "$window[@]" "$seen[@]"; engine_one 'arg=<+menu>')"
launch PICK=two LOST=1
ok 'failed handover does not leave its selector behind' same "$(record)" "$(lines "$window[@]" "$seen[@]"; engine_one 'arg=<+menu>')"
launch STALE=two SESSION="$app/MacOS/engine one"
ok 'session clears a stale selector' same "$(record)" "$(lines "$window[@]" "$seen[@]"; engine_one 'arg=<+menu>')"

for name in three '' ../two two/ /two . .. TWO ' two' 'two ' $'two\n' $'\ttwo' 'one two' '${PICK}' '*' "${(l:33::a:):-}" "${(l:9000::a:):-}"; do
  launch PICK="$name"
  refused "selector ${(qqqq)name[1,40]}" 'names a profile launcher.conf does not list'
done
print -rl -- 'run engine two' >"$res/launcher-three.conf"
launch PICK=three
refused 'unlisted file' 'names a profile launcher.conf does not list'

common=("${(@)common:#env APPLAUNCHER_WINDOW=1}")
restore
touch "$box/offer"
launch STAY=1 APPLAUNCHER_PROFILE=two
ok 'update marker opens the window once' same "$(record)" "$(lines "$window[@]" "$seen[@]" "APPLAUNCHER_WINDOW_IF=$box/offer")"
ok 'the marker is consumed' [ ! -e "$box/offer" ]
ok 'window keeps the daily check waiting' [ ! -e "$box/state/checked" ]

launch APPLAUNCHER_PROFILE=two
ok 'direct launch ignores an inherited selector' same "$(record)" "$(engine_one 'arg=<+menu>')"
for i in {1..100}; do [[ ! -s $box/daily ]] || break; sleep 0.05; done
ok 'direct launch runs the daily check without a selector' same "$(<"$box/daily")" 'daily unset'
rm "$box/state/checked"
launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE=two
ok 'play skips the daily check' [ ! -e "$box/state/checked" ]
launch APPLAUNCHER_WINDOW=1 STAY=1
ok 'window override still opens the window' same "$(record)" "$(lines "$window[@]" "$seen[@]")"
rm "$box/data two/pak"
launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE=two
refused 'missing data' 'No data for two.'
launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE=one
ok 'one profile does not need the data of another' [ "$code" = 0 ]
touch "$box/data two/pak"

for name in '' ../two two/x .. Two 'two ' ' two' '${HOME}' $'two\t' "${(l:33::a:):-}"; do
  restore
  print -r -- "profile $name" >>"$res/launcher.conf"
  launch
  refused "listed name ${(qqqq)name}" 'unsafe profile name'
done
restore
print -r -- "profile ${(l:32::a:):-}" >>"$res/launcher.conf"
print -r -- 'run engine two' >"$res/launcher-${(l:32::a:):-}.conf"
launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE="${(l:32::a:):-}"
ok 'longest name works' grep -qx 'start=engine two' "$box/record"
print -r -- 'profile two' >>"$res/launcher.conf"
launch
refused 'duplicate profile' 'lists a profile twice'
for line in 'run engine two' "home $box" "need $box" 'before helper' 'arg x' 'arg-unless X x' 'arg-folder-with pak|/' 'args-env X' 'arg-alone x'; do
  restore
  print -r -- "$line" >>"$res/launcher.conf"
  launch
  refused "common ${line%% *}" 'belongs in one'
done
for line in 'window window' "gate $box" 'window-if x' 'daily x|check'; do
  restore
  print -r -- "$line" >>"$res/launcher-two.conf"
  launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE=two
  refused "profile ${line%% *}" 'a profile cannot have this line'
done
restore
print -r -- 'profile one' >>"$res/launcher-two.conf"
launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE=two
refused 'nested profile' 'a profile cannot list profiles'
launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE=one
ok 'an unselected file is never read' [ "$code" = 0 ]
restore
rm "$res/launcher-two.conf"
launch APPLAUNCHER_PLAY=1 APPLAUNCHER_PROFILE=two
refused 'missing profile file' 'a profile has no file'

print -rl -- "env ROOT=$box" 'env COMMON=shared value' 'env APPLAUNCHER_WINDOW=1' 'window window' "$one[@]" >"$res/launcher.conf"
rm "$res"/launcher-*.conf
expected=$(lines "$window[@]" 'arg=<two words>' "$seen[@]" ENGINE=one ONLY_ONE=1; engine_one 'arg=<two words>')
launch 'two words'
ok 'app without profiles works as before' same "$(record)" "$expected"
print -rl -- "$two[@]" >"$res/launcher-two.conf"
for name in two ../two; do
  launch PICK="$name" APPLAUNCHER_PROFILE=two 'two words'
  ok 'app without profiles ignores a selector' same "$(record)" "$expected"
done
cc -Wall -Wextra -Werror -fsanitize=address -ftrivial-auto-var-init=pattern applauncher.c -o "$app/MacOS/launch"
print -rl -- 'run engine one' 'home ' >"$res/launcher.conf"
launch
ok 'an empty folder is left alone' [ "$code" = 0 ]
print -r -- "$checks profile handover checks passed"
