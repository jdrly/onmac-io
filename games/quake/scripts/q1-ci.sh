#!/bin/bash
set -euo pipefail

here=$(dirname "$0")
expected=$here/q1-ci-probes.txt

die() { echo "q1-ci: $*" >&2; exit 1; }

wanted() {
  local has token
  case ${2%%-*} in
    ironwail|ezquake) has=${2%%-*} ;;
    engines) has="ironwail ezquake" ;;
    release) has="release launcher handover" ;;
    launcher|renders|docs|none) has="" ;;
    *) has="ironwail ezquake release launcher handover" ;;
  esac
  case $2 in
    *launcher*) has+=" launcher handover" ;;
    *renders*) has+=" launcher" ;;
  esac
  [[ $3 == false ]] || has+=" kit"
  for token in ${1//,/ }; do
    [[ " $has " != *" $token "* ]] || return 0
  done
  return 1
}

pass() {
  local lane=${GITHUB_JOB:?} commit=${GITHUB_SHA:?}
  awk -v lane="$lane" -v probe="$1" '$2 == lane && $4 == probe { found = 1 } END { exit !found }' "$expected" || die "undeclared probe $1 in $lane"
  echo "$commit $(uname -s)-$(uname -m) $lane $1 $2" >> "$RUNNER_TEMP/q1-probes"
}

offscreen() {
  export Q1M_PROBE_DIR=$RUNNER_TEMP/$1 MTL_DEBUG_LAYER=1
  case $1 in
    qw-shot2d|qw-shot3d|qw-features) export MTL_SHADER_VALIDATION=${Q1M_SHADER_VALIDATION:-1} ;;
  esac
  case $1 in
    qw-shot2d) zsh "$here/q1-metal.zsh" shot ;;
    qw-shot3d) Q1M_SYNTHETIC=1 zsh "$here/q1-metal.zsh" shot q1mtl ;;
    qw-features) Q1M_SYNTHETIC=1 zsh "$here/q1-metal.zsh" feature-check ;;
    qw-timedemo) zsh "$here/q1-metal.zsh" timedemo ;;
    qw-restart) zsh "$here/q1-metal.zsh" restart-test ;;
    *) die "unknown off-screen probe $1" ;;
  esac
}

probe() {
  local group=$1 probe=$2
  SECONDS=0
  case $group:$probe in
    offscreen:*) offscreen "$probe" ;;
    qw:qw-darwin) zsh "$here/test-q1-metal-bundle.zsh" --darwin ;;
    qw:qw-*) zsh "$here/test-q1-metal-${probe#qw-}.zsh" ;;
    *:iw-*) zsh "$here/iw-metal.zsh" "${probe#iw-}" ;;
    *) die "no command for $group probe $probe" ;;
  esac
  pass "$probe" "$SECONDS"
}

run() {
  local lane=${GITHUB_JOB:?} scope=$1 only=$2 ran="" milestone on when probe group label
  [[ $only == setup || $only == iw || $only == qw || $only == offscreen ]] || die "unknown probe group $only"
  source "$here/../../shared/scripts/ci-jobs.sh"
  while read -r -u 3 milestone on when probe group label; do
    [[ $on == "$lane" && $group == "$only" ]] || continue
    ran=1
    wanted "$when" "$scope" false || continue
    if [[ $group == setup ]]; then
      probe "$group" "$probe" 3<&-
    else
      start "$probe" probe "$group" "$probe" 3<&-
    fi
  done 3< "$expected"
  [[ -n $ran ]] || die "no $only probes in $lane"
  finish
}

gate() {
  local scope=$1 kit=$2 reused=$3 records=$4 all=$RUNNER_TEMP/q1-records wants=$RUNNER_TEMP/q1-wanted
  local milestone lane when probe group label platform
  find "$records" -type f -name q1-probes -exec cat {} + > "$all"
  while read -r milestone lane when probe group label; do
    wanted "$when" "$scope" "$kit" || continue
    [[ " $reused " != *" $lane "* ]] || continue
    platform=Darwin-arm64
    [[ $lane != linux ]] || platform=Linux-x86_64
    echo "${GITHUB_SHA:?} $platform $lane $probe $milestone $label"
  done < "$expected" > "$wants"
  echo "### Quake 1 probes"
  echo "| Milestone | Job | Probe | Checks | Seconds |"
  echo "|---|---|---|---|---|"
  awk -v wants="$wants" '
    FILENAME == wants {
      key = $1 " " $2 " " $3 " " $4
      row = "| " $5 " | " $3 " | " $4 " | "
      expected[key]
      ok = results[key] == 1 && seconds[key] ~ /^[0-9]+$/
      if (!ok) bad = bad " " $3 "/" $4
      $1 = $2 = $3 = $4 = $5 = ""
      sub(/^ +/, "")
      print row $0 " | " (ok ? seconds[key] : results[key] + 0 " results") " |"
      next
    }
    { key = $1 " " $2 " " $3 " " $4; results[key]++; seconds[key] = $5 }
    END {
      if (bad) print "::error::expected exactly one result for each of:" bad
      for (key in results) if (!(key in expected)) { print "::error::unexpected result: " key; bad = key }
      exit bad != ""
    }
  ' "$all" "$wants"
}

case "${1:-}:$#" in
  pass:3|run:3|gate:5) "$@" ;;
  *) die "usage: q1-ci.sh pass <probe> <seconds> | run <scope> setup|iw|qw|offscreen | gate <scope> <kit> <reused jobs> <records>" ;;
esac
