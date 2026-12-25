#!/bin/zsh
set -euo pipefail
here=${0:A:h}
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
fail() { print -ru2 -- "$*"; exit 1; }

mkdir "$box/ci" "$box/repo"
cp "$here"/{q1-ci.sh,q1-ci-probes.txt,ci-jobs.sh} "$box/ci"
ci=(bash "$box/ci/q1-ci.sh")
export RUNNER_TEMP=$box
unset CI_JOB

cd "$box/repo"
git init -q
git config user.name test
git config user.email test@example.org
moved=games/quake/q1mtl/moved.swift
mkdir -p ${moved:h}
print base >$moved
git add .
git commit -qm base
base=$(git rev-parse HEAD)

check() {
  local expected=$1 kit=false f
  shift
  [[ " $*" != *" games/shared/kit/"* ]] || kit=true
  git reset -q --hard $base
  for f in "$@"; do mkdir -p ${f:h}; print change >>$f; done
  git add .
  git commit -qm change --allow-empty
  [[ $("${ci[@]}" scope $base HEAD) == "launcher=$expected"$'\n'"kit=$kit" ]] || fail "scope of $*: expected launcher=$expected and kit=$kit"
}

app=games/quake/app/Q1NativeMain.swift
kit=games/shared/kit/Sources/Window.swift
check true $app
check true $kit
check true $app $kit
check false
for f in \
  games/quake/iwmtl/frontend.c games/quake/iwmtl/sources.txt \
  games/quake/scripts/{iw-metal,q1-metal}.zsh games/quake/patches/ironwail/0002-renderer.patch \
  games/quake/patches/ezquake/0003-vcpkg-without-speex.patch games/quake/q1mtl/mtl_null.c \
  games/shared/applauncher/applauncher.c games/shared/scripts/{common,sparkle}.zsh \
  games/quake/scripts/release/quake-native.zsh games/quake/release/AppIcon.icon/icon.json \
  games/quake/scripts/{q1-ci.sh,q1-ci-probes.txt,ci-jobs.sh} .github/workflows/q1-metal.yml; do
  check false $f
  check false $app $f
  check false $f $kit
done

git reset -q --hard $base
mkdir -p games/quake/app
git mv $moved games/quake/app/
git commit -qm move
[[ $("${ci[@]}" scope $base HEAD) == launcher=false$'\n'* ]] || fail "a move into app/ hid an engine deletion"
! "${ci[@]}" scope missing HEAD 2>/dev/null || fail "accepted a bad base"

record() {
  rm -f "$box/q1-probes"
  awk -v on=$1 -v launcher=$2 -v kit=$3 '$2 == on && ($3 == "always" || $3 == "full" && launcher != "true" || $3 == "kit" && kit != "false") { print $4 }' \
    "$box/ci/q1-ci-probes.txt" | while read -r probe; do "${ci[@]}" pass $probe 3; done
}
missing() {
  ! out=$("${ci[@]}" gate $2 "$3" "$4" 2>&1) || fail "gate passed without $1"
  [[ $out == *"missing expected probes:"*" $1"* ]] || fail "$out"
}

for run in linux:false:false linux:: macos:false:false macos:false:true macos:: macos:true:false macos:true:true; do
  IFS=: read -r platform launcher kit <<<$run
  record $platform "$launcher" "$kit"
  "${ci[@]}" gate $platform "$launcher" "$kit" >"$box/summary"
  ! grep -q missing "$box/summary" || fail "complete $run run reported a gap"
  for probe in ${(f)"$(cut -d' ' -f1 "$box/q1-probes")"}; do
    grep -v "^$probe " "$box/q1-probes" >"$box/partial" || true
    cp "$box/q1-probes" "$box/all"
    mv "$box/partial" "$box/q1-probes"
    missing $probe $platform "$launcher" "$kit"
    mv "$box/all" "$box/q1-probes"
  done
done

record macos true true
missing metal-device macos false true
record macos true false
missing kit-releases macos true true
missing kit-releases macos true ""
record macos false true
! "${ci[@]}" pass iw-scene 3 2>/dev/null || fail "accepted an undeclared probe"
print "M1 macos full iw-scene iw one scene" >>"$box/ci/q1-ci-probes.txt"
missing iw-scene macos false true
"${ci[@]}" pass iw-scene 3
[[ $("${ci[@]}" gate macos false true) == *"| M1 | iw-scene | one scene | 3 |"* ]] || fail "the gate hides a probe's label"

cat >"$box/ci/iw-metal.zsh" <<'PROBE'
print -r -- "iw-$1" >>"$RUNNER_TEMP/ran"
cat >/dev/null
[[ iw-$1 != $BROKEN ]]
PROBE
cat >"$box/ci/q1-metal.zsh" <<'PROBE'
[[ $Q1M_PROBE_DIR == $RUNNER_TEMP/$CI_JOB && $MTL_DEBUG_LAYER == 1 ]] || exit 1
case "$* ${Q1M_SYNTHETIC:-0} ${MTL_SHADER_VALIDATION:-}" in
  "shot 0 0"|"shot q1mtl 1 0"|"feature-check 1 0"|"timedemo 0 "|"restart-test 0 ") print -r -- $CI_JOB >>"$RUNNER_TEMP/ran" ;;
  *) exit 1 ;;
esac
PROBE
for probe in source shaders bundle ab; do
  print -r -- 'name=${${0:t:r}#test-q1-metal-}; [[ "$*" != --darwin ]] || name=darwin
print -r -- "qw-$name" >>"$RUNNER_TEMP/ran"' >"$box/ci/test-q1-metal-$probe.zsh"
done
export BROKEN=none Q1M_SHADER_VALIDATION=0
for run in {linux,macos}" "{setup,iw,qw,offscreen}; do
  platform=${run% *} group=${run#* }
  rm -f "$box/ran" "$box/q1-probes"
  "${ci[@]}" run $platform $group </dev/null >"$box/out"
  wanted=$(awk -v on=$platform -v group=$group '$2 == on && $5 == group { print $4 }' "$box/ci/q1-ci-probes.txt" | sort)
  [[ -n $wanted && $(sort "$box/ran") == "$wanted" && $(cut -d' ' -f1 "$box/q1-probes" | sort) == "$wanted" ]] || fail "$run ran other probes: $(<"$box/out")"
  [[ $group == setup || $(sed -n 's/^::group::\(.*\): exit 0 .*/\1/p' "$box/out" | sort) == "$wanted" ]] || fail "$run did not print every log: $(<"$box/out")"
done
rm -f "$box/ran" "$box/q1-probes"
! out=$(BROKEN=iw-audit "${ci[@]}" run macos iw 2>&1 </dev/null) || fail "a failed probe passed"
[[ $out == *"::error::failed jobs: iw-audit" ]] || fail "$out"
[[ $(sort "$box/q1-probes" | cut -d' ' -f1) == "$(grep -vx iw-audit "$box/ran" | sort)" ]] || fail "a failed probe hid another result"
rm -f "$box/ran" "$box/q1-probes"
! BROKEN=iw-source "${ci[@]}" run linux setup >/dev/null 2>&1 </dev/null || fail "a failed fetch passed"
[[ $(<"$box/ran") == iw-source && ! -e "$box/q1-probes" ]] || fail "a failed fetch did not stop the build"
rm "$box/ci/test-q1-metal-ab.zsh"
! out=$("${ci[@]}" run macos qw 2>&1 </dev/null) || fail "a missing probe script passed"
[[ $out == *"::error::failed jobs: qw-ab" ]] || fail "$out"
rm -f "$box/q1-probes"
for group in nothing -; do
  ! "${ci[@]}" run macos $group >/dev/null 2>&1 || fail "an unknown group passed"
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
print "diff scopes, expected probes and owner checks passed"
