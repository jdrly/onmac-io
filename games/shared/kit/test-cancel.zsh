#!/bin/zsh
set -uo pipefail
here="${0:A:h}"
repo="${here:h:h}"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this measures Foundation's Process: run it on a Mac"; exit 1; }
out="${1:-$repo/work/kit-cancel}"
rm -rf "$out"; mkdir -p "$out"; out="${out:A}"
build="$here/.build"
mkdir -p "$build"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swiftc -parse-as-library -O -target arm64-apple-macos15.0 -o "$build/cancel-probe" "$here/Sources/Backend.swift" "$here/tools/CancelMain.swift" || exit 1

cat >"$out/backend.zsh" <<'SCRIPT'
#!/bin/zsh
trap 'print -r -- "@error Cancelled"; pkill -P $$ 2>/dev/null || true; exit 130' INT TERM
print -r -- "@step 1 1 A long step"
zsh -c 'print $$ >"$1"; exec sleep 8' _ "$1"
print -r -- "@done"
SCRIPT

checks=0 failures=0
ok() { checks=$((checks + 1)); if eval "$2"; then print -r -- "ok    $1"; else failures=$((failures + 1)); print -r -- "FAIL  $1"; fi; }
typeset -A r
probe() {
  local line
  r=()
  rm -f "$out/pid"
  "$build/cancel-probe" $1 "$out/backend.zsh" "$out/pid" >"$out/$1.txt" 2>&1
  for line in "${(@f)$(<"$out/$1.txt")}"; do r[${line%%=*}]=${line#*=}; done
  print -r -- "      $1: ${(j:, :)${(@f)$(<"$out/$1.txt")}}"
}

probe stop
ok "the command runs as the leader of a process group of its own, its step in that group" '[[ "$r[group_of_its_own]" == yes && "$r[step_in_that_group]" == yes ]]'
ok "Backend.stop: the step's program is gone within a second ($r[step_gone_after_ms] ms)" '(( r[step_gone_after_ms] >= 0 && r[step_gone_after_ms] < 1000 ))'
ok "and the script within two ($r[ended_after_ms] ms), with 130 and its word for it" '[[ "$r[ended]" == yes ]] && (( r[ended_after_ms] < 2000 )) && [[ "$r[exit]" == 130 && "$r[said_cancelled]" == yes ]]'

probe terminate
ok "Foundation's terminate(), as QL on Mac 0.1.0 calls it, does the same: the step gone within a second ($r[step_gone_after_ms] ms), the script within two ($r[ended_after_ms] ms)" \
  '(( r[step_gone_after_ms] >= 0 && r[step_gone_after_ms] < 1000 && r[ended_after_ms] < 2000 )) && [[ "$r[exit]" == 130 && "$r[said_cancelled]" == yes ]]'

probe one
print -r -- "note  a signal to the script's one process: the step went on for $r[step_gone_after_ms] ms, the script ended after $r[ended_after_ms] ms (exit $r[exit])"

print -r -- "$(( checks - failures )) passed, $failures failed"
(( failures == 0 ))
