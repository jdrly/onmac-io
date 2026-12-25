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
export RUNNER_TEMP=$box
unset CI_JOB

record() {
  rm -f "$box/q1-probes"
  awk -v on=$1 -v engine=${2%%-*} -v kit=$3 '$2 == on && ($3 == "always" || $3 == "kit" && kit != "false" ||
    $3 != "kit" && engine != "launcher" && (engine !~ /^(ironwail|ezquake|release)$/ || index("," $3 ",", "," engine ","))) { print $4 }' \
    "$ci/q1-ci-probes.txt" | while read -r probe; do "${q1[@]}" pass $probe 3; done
}
missing() {
  ! out=$("${q1[@]}" gate $2 "$3" "$4" 2>&1) || fail "gate passed without $1"
  [[ $out == *"missing expected probes:"*" $1"* ]] || fail "$out"
}

for run in linux:{full,ironwail,ezquake,release,}:false linux:: macos:{full,ironwail,ezquake,release,launcher}:false \
  macos:{full,ironwail,launcher}-kit:true macos::; do
  IFS=: read -r platform scope kit <<<$run
  record $platform "$scope" "$kit"
  "${q1[@]}" gate $platform "$scope" "$kit" >"$box/summary"
  ! grep -q missing "$box/summary" || fail "complete $run run reported a gap"
  for probe in ${(f)"$(cut -d' ' -f1 "$box/q1-probes")"}; do
    grep -v "^$probe " "$box/q1-probes" >"$box/partial" || true
    cp "$box/q1-probes" "$box/all"
    mv "$box/partial" "$box/q1-probes"
    missing $probe $platform "$scope" "$kit"
    mv "$box/all" "$box/q1-probes"
  done
done

record macos launcher-kit true
missing metal-device macos full-kit true
record macos launcher false
missing kit-releases macos launcher-kit true
missing kit-releases macos launcher ""
for engine other in ironwail qw-build ezquake iw-world release iw-world; do
  record macos $engine false
  "${q1[@]}" gate macos $engine false >"$box/summary"
  ! grep -q "| $other |" "$box/summary" || fail "$engine expects $other"
  missing $other macos full false
  missing $other macos "" false
  missing $other macos unknown false
done
record macos full true
! "${q1[@]}" pass iw-scene 3 2>/dev/null || fail "accepted an undeclared probe"
print "M1 macos ironwail iw-scene iw one scene" >>"$ci/q1-ci-probes.txt"
missing iw-scene macos full true
"${q1[@]}" pass iw-scene 3
[[ $("${q1[@]}" gate macos full true) == *"| M1 | iw-scene | one scene | 3 |"* ]] || fail "the gate hides a probe's label"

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
for run in {linux,macos}" "{setup,iw,qw,offscreen}; do
  platform=${run% *} group=${run#* }
  rm -f "$box/ran" "$box/q1-probes"
  "${q1[@]}" run $platform full $group </dev/null >"$box/out"
  wanted=$(awk -v on=$platform -v group=$group '$2 == on && $5 == group { print $4 }' "$ci/q1-ci-probes.txt" | sort)
  [[ -n $wanted && $(sort "$box/ran") == "$wanted" && $(cut -d' ' -f1 "$box/q1-probes" | sort) == "$wanted" ]] || fail "$run ran other probes: $(<"$box/out")"
  [[ $group == setup || $(sed -n 's/^::group::\(.*\): exit 0 .*/\1/p' "$box/out" | sort) == "$wanted" ]] || fail "$run did not print every log: $(<"$box/out")"
done
rm -f "$box/ran" "$box/q1-probes"
! out=$(BROKEN=iw-audit "${q1[@]}" run macos full iw 2>&1 </dev/null) || fail "a failed probe passed"
[[ $out == *"::error::failed jobs: iw-audit" ]] || fail "$out"
[[ $(sort "$box/q1-probes" | cut -d' ' -f1) == "$(grep -vx iw-audit "$box/ran" | sort)" ]] || fail "a failed probe hid another result"
rm -f "$box/ran" "$box/q1-probes"
! BROKEN=iw-source "${q1[@]}" run linux full setup >/dev/null 2>&1 </dev/null || fail "a failed fetch passed"
[[ $(<"$box/ran") == iw-source && ! -e "$box/q1-probes" ]] || fail "a failed fetch did not stop the build"
rm -f "$box/ran" "$box/q1-probes"
for group in setup iw qw offscreen; do "${q1[@]}" run macos ironwail $group </dev/null >"$box/out"; done
[[ $(sort "$box/ran") == "$(awk '$2 == "macos" && $5 != "-" && $4 ~ /^iw-/ { print $4 }' "$ci/q1-ci-probes.txt" | sort)" ]] || fail "an Ironwail run started other probes: $(<"$box/ran")"
rm "$ci/test-q1-metal-ab.zsh"
! out=$("${q1[@]}" run macos full qw 2>&1 </dev/null) || fail "a missing probe script passed"
[[ $out == *"::error::failed jobs: qw-ab" ]] || fail "$out"
rm -f "$box/q1-probes"
for group in nothing -; do
  ! "${q1[@]}" run macos full $group >/dev/null 2>&1 || fail "an unknown group passed"
  [[ ! -e "$box/q1-probes" ]] || fail "group $group reported probes it did not run"
done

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
