#!/bin/zsh
set -euo pipefail
here=${0:A:h}
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
cd "$box"
git init -q
git config user.name test
git config user.email test@example.org
mkdir -p games/quake/scripts games/shared/scripts
cp "$here/q1-metal.zsh" games/quake/scripts/
cp "${here:h:h}/shared/scripts/common.zsh" games/shared/scripts/
git add .
git commit -qm base
git update-ref refs/remotes/origin/main HEAD
cd games/quake

check() {
  local expected="$1" f actual
  shift
  git reset -q --hard origin/main
  for f in "$@"; do mkdir -p "${f:h}"; print >>"$f"; done
  git add ../..
  git commit -qm change --allow-empty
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
check "source verify"
check "source verify" ../quake2/README.md
check "build source verify bundle ab swift handover$renderer install" ../shared/scripts/common.zsh
check "build source verify swift handover$renderer" app/Main.swift q1mtl/world.m
print "verify scopes passed"
