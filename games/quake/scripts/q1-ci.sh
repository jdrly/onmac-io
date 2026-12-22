#!/bin/bash
set -euo pipefail

expected=$(dirname "$0")/q1-ci-probes.txt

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
  grep -q " $1\$" "$expected" || die "undeclared probe $1"
  echo "$1 $2" >> "$RUNNER_TEMP/q1-probes"
}

gate() {
  local platform=$1 launcher=$2 milestone on when probe seconds missing=""
  touch "$RUNNER_TEMP/q1-probes"
  case $platform in
    linux) echo "### Results on the null renderer (Linux)" ;;
    macos) echo "### Results on the GPU (macOS)" ;;
  esac
  echo "| Milestone | Probe | Seconds |"
  echo "|---|---|---|"
  while read -r milestone on when probe; do
    [[ $on == "$platform" ]] || continue
    [[ $when == always || $launcher != true ]] || continue
    seconds=$(awk -v probe="$probe" '$1 == probe { s = $2 } END { print s }' "$RUNNER_TEMP/q1-probes")
    [[ -n $seconds ]] || missing+=" $probe"
    echo "| $milestone | $probe | ${seconds:-missing} |"
  done < "$expected"
  [[ -z $missing ]] || die "missing expected probes:$missing"
}

case "${1:-}:$#" in
  scope:3|pass:3|gate:3) "$@" ;;
  *) die "usage: q1-ci.sh scope <base> <tip> | pass <probe> <seconds> | gate linux|macos <launcher>" ;;
esac
