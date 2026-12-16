#!/bin/zsh
set -euo pipefail
here=${0:A:h}
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
cd "$box"
git init -q
git config user.name test
git config user.email test@example.org
mkdir scripts
cp "$here/q1-metal.zsh" scripts/
cp "${here:h:h}/shared/scripts/common.zsh" scripts/
git add .
git commit -qm base
git update-ref refs/remotes/origin/quake/q1-metal HEAD

check() {
  local expected="$1" f actual
  shift
  git reset -q --hard origin/quake/q1-metal
  for f in "$@"; do mkdir -p "${f:h}"; print >>"$f"; done
  git add .
  git commit -qm change
  actual=$(scripts/q1-metal.zsh verify --scope auto --dry-run)
  [[ "$actual" == "[q1-metal] verify gates: $expected" ]] || { print -u2 "$*: $actual"; exit 1; }
}

renderer=" shaders shot shot3d feature-check timedemo restart-test"
check "build source verify$renderer" q1mtl/world.m
check "build source verify$renderer" scripts/test-q1-metal-shaders.zsh
check "build source verify bundle ab$renderer" scripts/q1-metal.zsh
check "source verify swift handover" app/Main.swift
check "source verify bundle ab" scripts/test-q1-metal-ab.zsh
check "source verify" docs/q1-metal.md
check "build source verify swift handover$renderer" app/Main.swift q1mtl/world.m
print "verify scopes passed"
