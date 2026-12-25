#!/bin/bash
set -euo pipefail

here=$(dirname "$0")
expected=$here/q1-ci-probes.txt

die() { echo "q1-ci: $*" >&2; exit 1; }

scope() {
  local files file launcher=true
  files=$(git diff --name-only --no-renames "$1...$2")
  while IFS= read -r file; do
    case "$file" in
      games/shared/kit/*|games/quake/app/*) ;;
      *) launcher=false ;;
    esac
  done <<< "$files"
  echo "launcher=$launcher"
}

pass() {
  awk -v probe="$1" '$4 == probe { found = 1 } END { exit !found }' "$expected" || die "undeclared probe $1"
  echo "$1 $2" >> "$RUNNER_TEMP/q1-probes"
}

run() {
  local platform=$1 wanted=$2 ran="" milestone on when probe group label
  [[ $wanted == iw || $wanted == qw ]] || die "unknown probe group $wanted"
  while read -r -u 3 milestone on when probe group label; do
    [[ $on == "$platform" && $group == "$wanted" ]] || continue
    ran=1
    SECONDS=0
    case $group in
      iw) zsh "$here/iw-metal.zsh" "${probe#iw-}" 3<&- ;;
      qw) zsh "$here/test-q1-metal-${probe#qw-}.zsh" 3<&- ;;
    esac
    pass "$probe" "$SECONDS"
  done 3< "$expected"
  [[ -n $ran ]] || die "no $wanted probes for $platform"
}

gate() {
  local platform=$1 launcher=$2 milestone on when probe group label seconds missing=""
  touch "$RUNNER_TEMP/q1-probes"
  case $platform in
    linux) echo "### Results on the null renderer (Linux)" ;;
    macos) echo "### Results on the GPU (macOS)" ;;
  esac
  echo "| Milestone | Probe | Checks | Seconds |"
  echo "|---|---|---|---|"
  while read -r milestone on when probe group label; do
    [[ $on == "$platform" ]] || continue
    [[ $when == always || $launcher != true ]] || continue
    seconds=$(awk -v probe="$probe" '$1 == probe { s = $2 } END { print s }' "$RUNNER_TEMP/q1-probes")
    [[ -n $seconds ]] || missing+=" $probe"
    echo "| $milestone | $probe | $label | ${seconds:-missing} |"
  done < "$expected"
  [[ -z $missing ]] || die "missing expected probes:$missing"
}

case "${1:-}:$#" in
  scope:3|pass:3|run:3|gate:3) "$@" ;;
  *) die "usage: q1-ci.sh scope <base> <tip> | pass <probe> <seconds> | run linux|macos iw|qw | gate linux|macos <launcher>" ;;
esac
