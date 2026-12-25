#!/bin/bash
set -euo pipefail

here=$(dirname "$0")
expected=$here/q1-ci-probes.txt

die() { echo "q1-ci: $*" >&2; exit 1; }

wanted() {
  case $1 in
    always) ;;
    kit) [[ $3 != false ]] ;;
    *) case $2 in
      launcher*) return 1 ;;
      ironwail*|ezquake*|release*) [[ ,$1, == *",${2%%-*},"* ]] ;;
    esac ;;
  esac
}

pass() {
  awk -v probe="$1" '$4 == probe { found = 1 } END { exit !found }' "$expected" || die "undeclared probe $1"
  echo "$1 $2" >> "$RUNNER_TEMP/q1-probes"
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
  local platform=$1 scope=$2 only=$3 ran="" milestone on when probe group label
  [[ $only == setup || $only == iw || $only == qw || $only == offscreen ]] || die "unknown probe group $only"
  source "$here/../../shared/scripts/ci-jobs.sh"
  while read -r -u 3 milestone on when probe group label; do
    [[ $on == "$platform" && $group == "$only" ]] || continue
    ran=1
    wanted "$when" "$scope" || continue
    if [[ $group == setup ]]; then
      probe "$group" "$probe" 3<&-
    else
      start "$probe" probe "$group" "$probe" 3<&-
    fi
  done 3< "$expected"
  [[ -n $ran ]] || die "no $only probes for $platform"
  finish
}

gate() {
  local platform=$1 scope=$2 kit=$3 milestone on when probe group label seconds missing=""
  touch "$RUNNER_TEMP/q1-probes"
  case $platform in
    linux) echo "### Results on the null renderer (Linux)" ;;
    macos) echo "### Results on the GPU (macOS)" ;;
  esac
  echo "| Milestone | Probe | Checks | Seconds |"
  echo "|---|---|---|---|"
  while read -r milestone on when probe group label; do
    [[ $on == "$platform" ]] || continue
    wanted "$when" "$scope" "$kit" || continue
    seconds=$(awk -v probe="$probe" '$1 == probe { s = $2 } END { print s }' "$RUNNER_TEMP/q1-probes")
    [[ -n $seconds ]] || missing+=" $probe"
    echo "| $milestone | $probe | $label | ${seconds:-missing} |"
  done < "$expected"
  [[ -z $missing ]] || die "missing expected probes:$missing"
}

case "${1:-}:$#" in
  pass:3|run:4|gate:4) "$@" ;;
  *) die "usage: q1-ci.sh pass <probe> <seconds> | run linux|macos <scope> setup|iw|qw|offscreen | gate linux|macos <scope> <kit>" ;;
esac
