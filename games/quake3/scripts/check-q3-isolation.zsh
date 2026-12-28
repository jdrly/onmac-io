#!/bin/zsh
set -euo pipefail

repo="${Q3_ISOLATION_REPO:-${0:A:h:h}}"
base="${1:-}"
(( $# <= 1 )) || { print -u2 -r -- "usage: check-q3-isolation.zsh [base-ref]"; exit 2; }

if [[ -n "$base" ]]; then
  git -C "$repo" rev-parse --verify --quiet "${base}^{commit}" >/dev/null || {
    print -u2 -r -- "[q3-isolation] unknown base ref: $base"
    exit 2
  }
else
  for base in origin/main main HEAD~1 ''; do
    [[ -n "$base" ]] || {
      print -u2 -r -- "[q3-isolation] cannot resolve base ref (tried origin/main, main, HEAD~1)"
      exit 2
    }
    ! git -C "$repo" rev-parse --verify --quiet "${base}^{commit}" >/dev/null || break
  done
fi

is_protected() {
  [[ "$1" == games/(quake-live|shared)/* ]]
}

collect_changed() {
  local top
  top="$(git -C "$repo" rev-parse --show-toplevel)" || return 1
  git -C "$top" -c core.quotePath=false diff --no-relative --no-renames --name-only "${base}...HEAD" || return 1
  git -C "$top" -c core.quotePath=false diff --no-relative --no-renames --name-only HEAD || return 1
  git -C "$top" -c core.quotePath=false ls-files --others --exclude-standard || return 1
}

out="$(collect_changed)" || {
  print -u2 -r -- "[q3-isolation] cannot list changes against $base"
  exit 2
}
typeset -aU changed=(${(f)out})
typeset -a violations=()

for f in "${changed[@]}"; do
  if is_protected "$f"; then
    violations+=("$f")
  fi
done

if (( $#violations > 0 )); then
  print -u2 -r -- "[q3-isolation] FAIL: protected QL/shared path(s) modified relative to $base:"
  for f in "${violations[@]}"; do
    print -u2 -r -- "  $f"
  done
  exit 1
fi

print -r -- "[q3-isolation] OK: ${#changed} changed path(s) checked against $base, 0 protected paths touched"
