#!/bin/bash
set -euo pipefail

here=$(dirname "$0")
expected=$here/q1-ci-probes.txt

die() { echo "q1-ci: $*" >&2; exit 1; }

scope() {
  local files file launcher=true kit=false
  files=$(git diff --name-only --no-renames "$1...$2")
  while IFS= read -r file; do
    case "$file" in
      games/shared/kit/*) kit=true ;;
      games/quake/app/*) ;;
      *) launcher=false ;;
    esac
  done <<< "$files"
  echo "launcher=$launcher"
  echo "kit=$kit"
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
  local platform=$1 wanted=$2 ran="" milestone on when probe group label
  [[ $wanted == setup || $wanted == iw || $wanted == qw || $wanted == offscreen ]] || die "unknown probe group $wanted"
  source "$here/ci-jobs.sh"
  while read -r -u 3 milestone on when probe group label; do
    [[ $on == "$platform" && $group == "$wanted" ]] || continue
    ran=1
    if [[ $group == setup ]]; then
      probe "$group" "$probe" 3<&-
    else
      start "$probe" probe "$group" "$probe" 3<&-
    fi
  done 3< "$expected"
  [[ -n $ran ]] || die "no $wanted probes for $platform"
  finish
}

gate() {
  local platform=$1 launcher=$2 kit=$3 milestone on when probe group label seconds missing=""
  touch "$RUNNER_TEMP/q1-probes"
  case $platform in
    linux) echo "### Results on the null renderer (Linux)" ;;
    macos) echo "### Results on the GPU (macOS)" ;;
  esac
  echo "| Milestone | Probe | Checks | Seconds |"
  echo "|---|---|---|---|"
  while read -r milestone on when probe group label; do
    [[ $on == "$platform" ]] || continue
    case $when in
      full) [[ $launcher != true ]] || continue ;;
      kit) [[ $kit != false ]] || continue ;;
    esac
    seconds=$(awk -v probe="$probe" '$1 == probe { s = $2 } END { print s }' "$RUNNER_TEMP/q1-probes")
    [[ -n $seconds ]] || missing+=" $probe"
    echo "| $milestone | $probe | $label | ${seconds:-missing} |"
  done < "$expected"
  [[ -z $missing ]] || die "missing expected probes:$missing"
}

case "${1:-}:$#" in
  scope:3|pass:3|run:3|gate:4) "$@" ;;
  *) die "usage: q1-ci.sh scope <base> <tip> | pass <probe> <seconds> | run linux|macos setup|iw|qw|offscreen | gate linux|macos <launcher> <kit>" ;;
esac
