#!/bin/zsh
set -euo pipefail
here=${0:A:h}
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
fail() { print -ru2 -- "$*"; exit 1; }

mkdir "$box/ci" "$box/repo"
cp "$here"/q1-ci{.sh,-probes.txt} "$box/ci"
ci=(bash "$box/ci/q1-ci.sh")
export RUNNER_TEMP=$box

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
  local expected=$1 f
  shift
  git reset -q --hard $base
  for f in "$@"; do mkdir -p ${f:h}; print change >>$f; done
  git add .
  git commit -qm change --allow-empty
  [[ $("${ci[@]}" scope $base HEAD) == "launcher=$expected" ]] || fail "scope of $*: expected launcher=$expected"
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
  games/quake/scripts/q1-ci{.sh,-probes.txt} .github/workflows/q1-metal.yml; do
  check false $f
  check false $app $f
  check false $f $kit
done

git reset -q --hard $base
mkdir -p games/quake/app
git mv $moved games/quake/app/
git commit -qm move
[[ $("${ci[@]}" scope $base HEAD) == launcher=false ]] || fail "a move into app/ hid an engine deletion"
! "${ci[@]}" scope missing HEAD 2>/dev/null || fail "accepted a bad base"

record() {
  rm -f "$box/q1-probes"
  awk -v on=$1 -v launcher=$2 '$2 == on && ($3 == "always" || launcher != "true") { print $4 }' \
    "$box/ci/q1-ci-probes.txt" | while read -r probe; do "${ci[@]}" pass $probe 3; done
}
missing() {
  ! out=$("${ci[@]}" gate $2 "$3" 2>&1) || fail "gate passed without $1"
  [[ $out == *"missing expected probes:"*" $1"* ]] || fail "$out"
}

for run in "linux false" "linux " "macos false" "macos true"; do
  platform=${run% *} launcher=${run#* }
  record $platform "$launcher"
  "${ci[@]}" gate $platform "$launcher" >"$box/summary"
  ! grep -q missing "$box/summary" || fail "complete $run run reported a gap"
  for probe in ${(f)"$(cut -d' ' -f1 "$box/q1-probes")"}; do
    grep -v "^$probe " "$box/q1-probes" >"$box/partial" || true
    cp "$box/q1-probes" "$box/all"
    mv "$box/partial" "$box/q1-probes"
    missing $probe $platform "$launcher"
    mv "$box/all" "$box/q1-probes"
  done
done

record macos true
missing metal-device macos false
record macos false
! "${ci[@]}" pass iw-scene 3 2>/dev/null || fail "accepted an undeclared probe"
print "M1 macos full iw-scene iw one scene" >>"$box/ci/q1-ci-probes.txt"
missing iw-scene macos false
"${ci[@]}" pass iw-scene 3
[[ $("${ci[@]}" gate macos false) == *"| M1 | iw-scene | one scene | 3 |"* ]] || fail "the gate hides a probe's label"

cat >"$box/ci/iw-metal.zsh" <<'PROBE'
print -r -- "iw-$1" >>"$RUNNER_TEMP/ran"
cat >/dev/null
[[ iw-$1 != $BROKEN ]]
PROBE
for probe in source shaders bundle ab; do
  print -r -- 'print -r -- "qw-${${0:t:r}#test-q1-metal-}" >>"$RUNNER_TEMP/ran"' >"$box/ci/test-q1-metal-$probe.zsh"
done
export BROKEN=none
for run in "linux iw" "linux qw" "macos iw" "macos qw"; do
  platform=${run% *} group=${run#* }
  rm -f "$box/ran" "$box/q1-probes"
  "${ci[@]}" run $platform $group </dev/null
  wanted=$(awk -v on=$platform -v group=$group '$2 == on && $5 == group { print $4 }' "$box/ci/q1-ci-probes.txt")
  [[ -n $wanted && $(<"$box/ran") == "$wanted" && $(cut -d' ' -f1 "$box/q1-probes") == "$wanted" ]] || fail "$run ran other probes"
done
rm -f "$box/ran" "$box/q1-probes"
! BROKEN=iw-audit "${ci[@]}" run macos iw 2>/dev/null </dev/null || fail "a failed probe passed"
[[ $(tail -1 "$box/ran") == iw-audit && $(tail -1 "$box/q1-probes") == iw-build\ * ]] || fail "a failed probe did not stop the run"
rm -f "$box/q1-probes"
for group in nothing -; do
  ! "${ci[@]}" run macos $group 2>/dev/null || fail "an unknown group passed"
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
