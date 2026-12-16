#!/bin/zsh
set -euo pipefail

repo="${Q3_ISOLATION_REPO:-${0:A:h:h}}"
shared="${repo:h}/shared"
base="${1:-}"
(( $# <= 1 )) || { print -u2 -r -- "usage: check-q3-isolation.zsh [base-ref]"; exit 2; }

if [[ -n "$base" ]]; then
  git -C "$repo" rev-parse --verify --quiet "${base}^{commit}" >/dev/null || {
    print -u2 -r -- "[q3-isolation] unknown base ref: $base"
    exit 2
  }
else
  if git -C "$repo" rev-parse --verify --quiet "origin/quake/q3-metal^{commit}" >/dev/null; then
    base="origin/quake/q3-metal"
  elif git -C "$repo" rev-parse --verify --quiet "quake/q3-metal^{commit}" >/dev/null; then
    base="quake/q3-metal"
  elif git -C "$repo" rev-parse --verify --quiet "HEAD~1^{commit}" >/dev/null; then
    base="HEAD~1"
  else
    print -u2 -r -- "[q3-isolation] cannot resolve base ref (tried origin/quake/q3-metal, quake/q3-metal, HEAD~1)"
    exit 2
  fi
fi

is_protected() {
  case "$1" in
    renderermtl|renderermtl/*|\
    glmt|glmt/*|\
    app/kit|app/kit/*|\
    app/games/firststart|app/games/firststart/*|\
    patches/ioquakezero|patches/ioquakezero/*|\
    scripts/ql-native.zsh|\
    scripts/test-ql-native-*|\
    scripts/check-mtl-*|\
    release/quakelive-native|release/quakelive-native/*)
      return 0 ;;
  esac
  return 1
}

typeset -A seen=()
local -a changed=() violations=()
local f

while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  if [[ -z "${seen[$f]:-}" ]]; then
    seen[$f]=1
    changed+=("$f")
  fi
done < <(
  git -C "$repo" diff --no-renames --name-only "${base}...HEAD"
  git -C "$repo" diff --no-renames --name-only HEAD
  git -C "$repo" ls-files --others --exclude-standard
)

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
