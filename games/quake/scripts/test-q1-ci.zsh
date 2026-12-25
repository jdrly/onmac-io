#!/bin/zsh
set -euo pipefail
here=${0:A:h}
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
fail() { print -ru2 -- "$*"; exit 1; }

ci=$box/quake/scripts
mkdir -p "$ci" "$box/shared/scripts"
cp "$here"/{q1-ci.sh,q1-ci-probes.txt} "$ci"
cp "$here/../../shared/scripts/ci-jobs.sh" "$box/shared/scripts"
q1=(bash "$ci/q1-ci.sh")
mkdir "$box/tools"
print '#!/bin/sh
[ "$GITHUB_JOB" = linux ] && set -- "$1" Linux x86_64 || set -- "$1" Darwin arm64
[ "$1" = -s ] && echo "$2" || echo "$3"' >"$box/tools/uname"
chmod +x "$box/tools/uname"
path=("$box/tools" $path)
export RUNNER_TEMP=$box GITHUB_SHA=${(l:40::a:):-} GITHUB_JOB=linux
unset CI_JOB
lanes=(linux mac-ezquake mac-ironwail mac-launcher mac-release)
records=$box/records

record() {
  local lane probe platform
  rm -rf "$records"
  for lane probe in $@; do
    mkdir -p "$records/q1-probes-$lane"
    platform=Darwin-arm64
    [[ $lane != linux ]] || platform=Linux-x86_64
    print -r -- "$GITHUB_SHA $platform $lane $probe 3" >>"$records/q1-probes-$lane/q1-probes"
  done
}
gate() { "${q1[@]}" gate "$1" "$2" "$3" "$records"; }
passes() { gate "$@" >"$box/summary" 2>&1 || fail "$scope: $(<"$box/summary")"; }
refuses() {
  local says=$1
  shift
  ! out=$(gate "$@" 2>&1) || fail "the gate passed, wanted: $says"
  [[ $out == *"$says"* ]] || fail "wanted $says, got: $out"
}
rows() { awk -v tokens="$1" '{ n = split($3, all, ","); for (i = 1; i <= n; i++) if (index(" " tokens " ", " " all[i] " ")) { print $2, $4; next } }' "$ci/q1-ci-probes.txt"; }

every="ironwail ezquake release launcher handover"
for scope kit tokens in \
  full false $every full-kit true "$every kit" "" "" "$every kit" unknown false $every \
  ironwail false ironwail ezquake false ezquake engines false "ironwail ezquake" \
  release false "release launcher handover" release-kit true "release launcher handover kit" \
  launcher false "launcher handover" launcher-kit true "launcher handover kit" renders-kit true "launcher kit" \
  ironwail-launcher false "ironwail launcher handover" ezquake-renders-kit true "ezquake launcher kit"; do
  wanted=(${(f)"$(rows $tokens)"})
  record ${=wanted}
  passes "$scope" "$kit" ""
  [[ $(grep -c '| 3 |$' "$box/summary") == $#wanted ]] || fail "$scope: $(<"$box/summary")"
  [[ $scope == full-kit ]] || continue
  for row in $wanted; do
    lane=${row% *} probe=${row#* }
    file=$records/q1-probes-$lane/q1-probes
    cp "$file" "$box/kept"
    grep -v " $probe 3$" "$box/kept" >"$file" || true
    refuses "exactly one result for each of: $lane/$probe" "$scope" "$kit" ""
    cp "$box/kept" "$file"
  done
done

for scope in docs none; do
  rm -rf "$records"
  mkdir "$records"
  passes $scope false ""
done
for engine tokens other in ironwail ironwail mac-ezquake/qw-build ezquake ezquake mac-ironwail/iw-world \
  release "release launcher handover" mac-ironwail/iw-world engines "ironwail ezquake" mac-release/upgrade; do
  record ${=${(f)"$(rows $tokens)"}}
  passes $engine false ""
  ! grep -q "| ${other%/*} | ${other#*/} |" "$box/summary" || fail "$engine expects $other"
  refuses " $other" full false ""
done
record ${=${(f)"$(rows launcher)"}}
passes renders false ""
refuses "mac-launcher/handover" launcher false ""
refuses "mac-launcher/kit-releases" renders-kit true ""

wanted=(${(f)"$(rows $every)"})
for lane in $lanes; do
  record ${=${wanted:#$lane *}}
  refuses "exactly one result for each of: $lane/" full false ""
  passes full false $lane
done
record ${=wanted}
refuses "unexpected result: $GITHUB_SHA Darwin-arm64 mac-launcher" full false mac-launcher
file=$records/q1-probes-mac-release/q1-probes
cp "$file" "$box/kept"
sed "s/^$GITHUB_SHA/${(l:40::b:):-}/" "$box/kept" >"$file"
refuses "exactly one result for each of: mac-release/" full false ""
sed "s/Darwin-arm64/Linux-x86_64/" "$box/kept" >"$file"
refuses "exactly one result for each of: mac-release/" full false ""
sed -n 1p "$box/kept" | cat "$box/kept" - >"$file"
refuses "exactly one result for each of: mac-release/" full false ""
{ cat "$box/kept"; print "$GITHUB_SHA Darwin-arm64 mac-release iw-scene 3" } >"$file"
refuses "unexpected result: $GITHUB_SHA Darwin-arm64 mac-release iw-scene" full false ""
rm -rf "$records"
for lane in $lanes; do
  mkdir -p "$records/$lane"
  for row in ${(M)wanted:#$lane *}; do GITHUB_JOB=$lane "${q1[@]}" pass ${row#* } 3; done
  mv "$box/q1-probes" "$records/$lane"
done
passes full false ""
for lane probe in mac-ironwail iw-scene linux qw-staging nothing tools; do
  ! GITHUB_JOB=$lane "${q1[@]}" pass $probe 3 2>/dev/null || fail "accepted the undeclared probe $probe in $lane"
done
print "M1 mac-ironwail ironwail iw-scene iw one scene" >>"$ci/q1-ci-probes.txt"
record ${=wanted}
refuses "exactly one result for each of: mac-ironwail/iw-scene" full false ""
record ${=wanted} mac-ironwail iw-scene
passes full false ""
grep -qF "| M1 | mac-ironwail | iw-scene | one scene | 3 |" "$box/summary" || fail "the gate hides a probe's label"

cat >"$ci/iw-metal.zsh" <<'PROBE'
print -r -- "iw-$1" >>"$RUNNER_TEMP/ran"
cat >/dev/null
[[ iw-$1 != $BROKEN ]]
PROBE
cat >"$ci/q1-metal.zsh" <<'PROBE'
[[ $Q1M_PROBE_DIR == $RUNNER_TEMP/$CI_JOB && $MTL_DEBUG_LAYER == 1 ]] || exit 1
case "$* ${Q1M_SYNTHETIC:-0} ${MTL_SHADER_VALIDATION:-}" in
  "shot 0 0"|"shot q1mtl 1 0"|"feature-check 1 0"|"timedemo 0 "|"restart-test 0 ") print -r -- $CI_JOB >>"$RUNNER_TEMP/ran" ;;
  *) exit 1 ;;
esac
PROBE
for probe in source shaders bundle ab; do
  print -r -- 'name=${${0:t:r}#test-q1-metal-}; [[ "$*" != --darwin ]] || name=darwin
print -r -- "qw-$name" >>"$RUNNER_TEMP/ran"' >"$ci/test-q1-metal-$probe.zsh"
done
export BROKEN=none Q1M_SHADER_VALIDATION=0
for run in linux" "{setup,iw,qw,offscreen} "mac-ezquake "{qw,offscreen} "mac-ironwail "{setup,iw} "mac-release qw"; do
  export GITHUB_JOB=${run% *}
  group=${run#* }
  rm -f "$box/ran" "$box/q1-probes"
  "${q1[@]}" run full $group </dev/null >"$box/out"
  wanted=$(awk -v on=$GITHUB_JOB -v group=$group '$2 == on && $5 == group { print $4 }' "$ci/q1-ci-probes.txt" | sort)
  [[ -n $wanted && $(sort "$box/ran") == "$wanted" && $(cut -d' ' -f4 "$box/q1-probes" | sort) == "$wanted" ]] || fail "$run ran other probes: $(<"$box/out")"
  [[ $group == setup || $(sed -n 's/^::group::\(.*\): exit 0 .*/\1/p' "$box/out" | sort) == "$wanted" ]] || fail "$run did not print every log: $(<"$box/out")"
done
rm -f "$box/ran" "$box/q1-probes"
export GITHUB_JOB=mac-ironwail
! out=$(BROKEN=iw-audit "${q1[@]}" run full iw 2>&1 </dev/null) || fail "a failed probe passed"
[[ $out == *"::error::failed jobs: iw-audit" ]] || fail "$out"
[[ $(cut -d' ' -f4 "$box/q1-probes" | sort) == "$(grep -vx iw-audit "$box/ran" | sort)" ]] || fail "a failed probe hid another result"
rm -f "$box/ran" "$box/q1-probes"
! GITHUB_JOB=linux BROKEN=iw-source "${q1[@]}" run full setup >/dev/null 2>&1 </dev/null || fail "a failed fetch passed"
[[ $(<"$box/ran") == iw-source && ! -e "$box/q1-probes" ]] || fail "a failed fetch did not stop the build"
rm -f "$box/ran" "$box/q1-probes"
for lane group in mac-ironwail setup mac-ironwail iw mac-ezquake qw mac-ezquake offscreen mac-release qw; do GITHUB_JOB=$lane "${q1[@]}" run ironwail $group </dev/null >"$box/out"; done
[[ $(sort "$box/ran") == "$(awk '$2 == "mac-ironwail" && $5 != "-" && $4 ~ /^iw-/ { print $4 }' "$ci/q1-ci-probes.txt" | sort)" ]] || fail "an Ironwail run started other probes: $(<"$box/ran")"
rm "$ci/test-q1-metal-ab.zsh"
export GITHUB_JOB=mac-ezquake
! out=$("${q1[@]}" run full qw 2>&1 </dev/null) || fail "a missing probe script passed"
[[ $out == *"::error::failed jobs: qw-ab" ]] || fail "$out"
rm -f "$box/q1-probes"
for group in nothing - setup; do
  ! "${q1[@]}" run full $group >/dev/null 2>&1 || fail "an unknown group passed"
  [[ ! -e "$box/q1-probes" ]] || fail "group $group reported probes it did not run"
done

steps=$(awk '$5 == "-" && $2 != "mac-launcher" && $3 !~ /(^|,)release(,|$)/ { print $2 "/" $4 }' "$here/q1-ci-probes.txt")
[[ -z $steps ]] || fail "release runs record probes the gate does not expect: $steps"

export IW_OWNER=$box/owner.txt
owner=(zsh "$here/iw-metal.zsh" owner)
checks=(${(f)"$(cut -d' ' -f1 "$here/../iwmtl/owner.txt")"})
! out=$("${owner[@]}") || fail "owner checks passed without a result"
[[ $(grep -c '| pending |' <<<$out) == $#checks ]] || fail "$out"
for refused in "nothing|pass|1.0" "id1 Quake:|pass|1.0" "ad|maybe|1.0" "ad|pass"; do
  ! "${owner[@]}" "${(@s:|:)refused}" 2>/dev/null || fail "recorded $refused"
done
[[ ! -e $IW_OWNER ]] || fail "a refused result was written"
for check in $checks; do out=$("${owner[@]}" $check pass "version 1.0") || [[ $check != $checks[-1] ]] || fail "$out"; done
! out=$("${owner[@]}" ad fail "version 1.1 | crash") || fail "a failed check passed"
[[ $out == *"| ad | fail | "*" version 1.1   crash |"* && $(grep -c '| pass |' <<<$out) == $(( $#checks - 1 )) ]] || fail "$out"
print "expected probes and owner checks passed"
